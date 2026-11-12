/// The ticket flow of uploads.
library;

import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'upload.dart';
import 'upload_contracts.dart';
import 'upload_issues.dart';
import 'upload_purpose.dart';
import 'upload_store.dart';

/// The upload tickets of an app: the purposes, the store, and the routes of the ticket flow.
///
/// Add [routes] to the routes of the app:
///
/// ```dart
/// final uploads = Uploads<ShopDeps>(store: (deps) => deps.uploads, purposes: shopPurposes);
/// App.build(routes: [...shopRoutes, ...uploads.routes], …);
/// ```
///
/// A handler claims an upload with [claim]. Each method gives a `Fail` and does not throw.
final class Uploads<D> {
  /// Makes the uploads with the [store] of the dependencies and the [purposes].
  ///
  /// The URL of a ticket expires after [ticketTtl]. The [clock] gives the current time. The default is the time of
  /// the system in UTC.
  Uploads({
    required this.store,
    required this.purposes,
    this.ticketTtl = const Duration(minutes: 15),
    DateTime Function()? clock,
    Random? random,
  }) : clock = clock ?? (() => DateTime.now().toUtc()),
       _random = random ?? Random.secure();

  /// Gives the upload store of the dependencies of a request.
  final UploadStore Function(D dependencies) store;

  /// The purposes by name.
  final UploadPurposes purposes;

  /// The time after which the URL of a ticket does not take the bytes.
  final Duration ticketTtl;

  /// Gives the current time.
  final DateTime Function() clock;

  final Random _random;

  /// The routes of the ticket flow:
  ///
  /// - `POST /uploads` gives a ticket for a purpose.
  /// - `GET /uploads/{uploadId}` gives the state of an upload.
  /// - `POST /uploads/{uploadId}/complete` tells that the bytes are in the store.
  late final List<Route<Object?, D>> routes = [
    Route<IncomingUploadRequest, D>.of(requestUpload, (deps) => _TicketHandler(this, store(deps))),
    Route<String, D>.of(getUpload, (deps) => _GetHandler(this, store(deps))),
    Route<String, D>.of(completeUpload, (deps) => _CompleteHandler(this, store(deps))),
  ];

  /// Makes the state of a held upload `ready`. If the upload is not pending, gives a `Fail`.
  Future<Checked<Upload>> accept(D dependencies, String uploadId) async {
    final uploads = store(dependencies);
    // Accept only an upload whose bytes came. `received` also moves the bytes to a key that the ticket cannot write.
    switch (await uploads.received(uploadId)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: false):
        return Fail(Issues.single(UploadNotReady(uploadId, UploadState.pending.name)));
      case Pass(value: true):
    }
    return _move(uploads, uploadId, .ready);
  }

  /// Makes the state of a held upload `rejected`, with the [reason]. If the upload is not pending, gives a `Fail`.
  Future<Checked<Upload>> reject(D dependencies, String uploadId, String reason) =>
      _move(store(dependencies), uploadId, .rejected, reason: reason);

  /// Claims the upload [uploadId] for the [purpose] and the [subject], and gives it.
  ///
  /// Each issue of a `Fail` is at [at], for example the pointer of the `uploadId` field of the body:
  ///
  /// - `upload_not_found` if there is no such upload, if it belongs to a different subject, or if it expired.
  /// - `upload_purpose_mismatch` if the upload has a different purpose.
  /// - `upload_not_ready` if the upload is pending or rejected.
  /// - `upload_already_claimed` if a request claimed it before.
  Future<Checked<Upload>> claim(
    D dependencies,
    String uploadId, {
    required String purpose,
    required String subject,
    IssuePath at = .body,
  }) async {
    final uploads = store(dependencies);
    final Upload upload;
    switch (await _owned(uploads, uploadId, subject, at)) {
      case Pass(:final value):
        upload = value;
      case Fail(:final issues):
        return Fail(issues);
    }
    final IssueKind? problem = switch (upload) {
      Upload(purpose: final other) when other != purpose => UploadPurposeMismatch(purpose, other),
      Upload(state: UploadState.claimed) => UploadAlreadyClaimed(uploadId),
      Upload(state: UploadState.ready) => null,
      Upload(:final state) => UploadNotReady(uploadId, state.name),
    };
    if (problem != null) return Fail(Issues.single(problem, at: at));
    final claimed = upload.withState(.claimed);
    return switch (await uploads.save(claimed, expected: .ready)) {
      Pass() => Pass(claimed),
      // An other request changed the state after the read, for example a claim at the same time.
      Fail(:final issues) when issues.any((issue) => issue.kind is Conflict) => Fail(
        Issues.single(UploadAlreadyClaimed(uploadId), at: at),
      ),
      Fail(:final issues) => Fail(issues),
    };
  }

  /// Gives the upload [uploadId] of the [subject] that did not expire.
  ///
  /// If the store fails, gives its issues. Then the reply is not `404`: see `_rejectOwned`.
  Future<Checked<Upload>> _owned(UploadStore uploads, String uploadId, String subject, IssuePath at) async =>
      switch (await uploads.find(uploadId)) {
        Pass(value: final upload?) when upload.subject == subject && clock().isBefore(upload.expiresAt) => Pass(upload),
        Pass() => Fail(Issues.single(UploadNotFound(uploadId), at: at)),
        Fail(:final issues) => Fail(issues),
      };

  Future<Checked<Upload>> _move(UploadStore uploads, String uploadId, UploadState state, {String? reason}) async {
    switch (await uploads.find(uploadId)) {
      case Pass(value: final upload?) when upload.state == .pending:
        final moved = upload.withState(state, reason: reason);
        return switch (await uploads.save(moved, expected: .pending)) {
          Pass() => Pass(moved),
          Fail(:final issues) when issues.any((issue) => issue.kind is Conflict) => Fail(
            Issues.single(UploadNotReady(uploadId, upload.state.name)),
          ),
          Fail(:final issues) => Fail(issues),
        };
      case Pass(value: final upload?):
        return Fail(Issues.single(UploadNotReady(uploadId, upload.state.name)));
      case Pass():
        return Fail(Issues.single(UploadNotFound(uploadId)));
      case Fail(:final issues):
        return Fail(issues);
    }
  }

  String _newId() => 'upl_${List.generate(12, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
}

/// Gives a ticket: `POST /uploads`.
final class _TicketHandler<D> extends ActionHandler<IncomingUploadRequest> {
  _TicketHandler(this._uploads, this._store);

  final Uploads<D> _uploads;
  final UploadStore _store;

  @override
  Future<Reply> handle(IncomingUploadRequest incoming, RequestContext ctx) async {
    final purpose = _uploads.purposes[incoming.purpose];
    if (purpose == null) {
      return Reply.fail(
        NotOneOf(_uploads.purposes.byName.keys.toList()),
        at: IssuePath.body / 'purpose',
      );
    }
    if (purpose.who?.call(ctx) case Fail(:final issues)) return Reply.reject(issues);
    final contentType = mediaTypeOf(incoming.contentType);
    final issues = [
      if (contentType == null || !purpose.accepts(contentType))
        Issue(
          FileTypeNotAllowed(incoming.contentType, purpose.types.toList()),
          at: IssuePath.body / 'contentType',
        ),
      if (incoming.size > purpose.maxBytes)
        Issue(
          TooLarge(Bound(measure: .value, limit: purpose.maxBytes)),
          at: IssuePath.body / 'size',
        ),
    ];
    if (Issues.tryOf(issues) case final found?) return Reply.reject(found);
    final now = _uploads.clock();
    final upload = Upload(
      id: _uploads._newId(),
      purpose: incoming.purpose,
      subject: ctx.identity!.subject,
      contentType: contentType!,
      size: incoming.size,
      sha256: incoming.sha256,
      createdAt: now,
      expiresAt: now.add(purpose.ttl),
    );
    return switch (await _store.open(upload, expiresAt: now.add(_uploads.ticketTtl))) {
      Pass(value: final ticket) => Reply.created(
        outgoingUploadTicket.of(ticket),
        location: Uri(path: '/uploads/${ticket.uploadId}'),
      ),
      Fail(:final issues) => Reply.reject(issues),
    };
  }
}

/// Gives the state of an upload: `GET /uploads/{uploadId}`.
final class _GetHandler<D> extends ActionHandler<String> {
  _GetHandler(this._uploads, this._store);

  final Uploads<D> _uploads;
  final UploadStore _store;

  @override
  Future<Reply> handle(String uploadId, RequestContext ctx) async =>
      switch (await _uploads._owned(_store, uploadId, ctx.identity!.subject, IssuePath.path / 'uploadId')) {
        Pass(value: final upload) => Reply.ok(outgoingUpload.of(upload)),
        Fail(:final issues) => _rejectOwned(issues),
      };
}

/// Tells that the bytes are in the store: `POST /uploads/{uploadId}/complete`.
///
/// If the store has all bytes, a pending upload becomes ready. With a held purpose, it stays pending until the app
/// calls `Uploads.accept`. If the store does not have all bytes, the reply is `409` with `upload_not_ready`, also
/// for a held purpose. The store then moves the bytes to `objectKey`, where the URL of the ticket cannot change them.
/// Thus the app reads the bytes of a held upload from `objectKey` after `complete`.
final class _CompleteHandler<D> extends ActionHandler<String> {
  _CompleteHandler(this._uploads, this._store);

  final Uploads<D> _uploads;
  final UploadStore _store;

  @override
  Future<Reply> handle(String uploadId, RequestContext ctx) async {
    final at = IssuePath.path / 'uploadId';
    final Upload upload;
    switch (await _uploads._owned(_store, uploadId, ctx.identity!.subject, at)) {
      case Pass(:final value):
        upload = value;
      case Fail(:final issues):
        return _rejectOwned(issues);
    }
    if (upload.state != .pending) return Reply.ok(outgoingUpload.of(upload));
    switch (await _store.received(uploadId)) {
      case Pass(value: false):
        return Reply.fail(UploadNotReady(uploadId, upload.state.name), at: at);
      case Fail(:final issues):
        return Reply.reject(issues);
      case Pass(value: true):
    }
    // A held upload stays pending until the app checks its bytes and calls `Uploads.accept`.
    if (_uploads.purposes[upload.purpose]?.hold != false) return Reply.ok(outgoingUpload.of(upload));
    final ready = upload.withState(.ready);
    return switch (await _store.save(ready, expected: .pending)) {
      Pass() => Reply.ok(outgoingUpload.of(ready)),
      Fail(:final issues) when issues.any((issue) => issue.kind is Conflict) => switch (await _store.find(uploadId)) {
        Pass(value: final found?) => Reply.ok(outgoingUpload.of(found)),
        Pass() || Fail() => Reply.reject(issues),
      },
      Fail(:final issues) => Reply.reject(issues),
    };
  }
}

/// Gives the reply for the issues of `Uploads._owned`.
///
/// An upload that is not there gives `404`. A store that fails gives the status of its issues, for example `502`.
/// Then the client can send the request again.
Reply _rejectOwned(Issues issues) =>
    Reply.reject(issues, status: issues.any((issue) => issue.kind is UploadNotFound) ? 404 : null);
