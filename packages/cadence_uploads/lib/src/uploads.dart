/// The ticket flow of uploads.
library;

import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'upload.dart';
import 'upload_contracts.dart';
import 'upload_id.dart';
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
  final UploadStore Function(D deps) store;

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
  Future<Checked<Upload>> accept(UploadId uploadId, D deps) async {
    final uploads = store(deps);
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
  Future<Checked<Upload>> reject(UploadId uploadId, String reason, D deps) =>
      _move(store(deps), uploadId, .rejected, reason: reason);

  /// Claims the upload [uploadId] for the [purpose] and the [subject], and gives it.
  ///
  /// Each issue of a `Fail` is at [at], for example the pointer of the `uploadId` field of the body:
  ///
  /// - `upload_not_found` if there is no such upload, if it belongs to a different subject, or if it expired.
  /// - `upload_purpose_mismatch` if the upload has a different purpose.
  /// - `upload_not_ready` if the upload is pending or rejected.
  /// - `upload_already_claimed` if a request claimed it before.
  ///
  /// The store keeps the claim at once. If the work of the request does not commit, the engine sets the upload back
  /// to `ready`.
  Future<Checked<Upload>> claim(
    UploadId uploadId,
    D deps, {
    required String purpose,
    required String subject,
    IssuePath at = .body,
  }) async {
    final uploads = store(deps);
    final owned = await _owned(uploads, at, uploadId, subject: subject);
    if (owned case Fail(:final issues)) return Fail(issues);
    final upload = owned.valueOrNull!;
    if (_claimProblem(upload, purpose) case final problem?) return Fail(Issues.single(problem, at: at));
    final claimed = upload.withState(.claimed);
    return switch (await uploads.save(claimed, expected: .ready)) {
      Pass() => _releasedOnRollback(uploads, upload, claimed),
      // Another request changed the state after the read, for example a claim at the same time.
      Fail(:final issues) when issues.any((issue) => issue.kind is Conflict) => Fail(
        Issues.single(UploadAlreadyClaimed(uploadId), at: at),
      ),
      Fail(:final issues) => Fail(issues),
    };
  }

  /// Gives the [claimed] upload. If the work of the request does not commit, the engine sets the [upload] back to
  /// `ready`. Then a retry of the request can claim it again.
  static Checked<Upload> _releasedOnRollback(UploadStore uploads, Upload upload, Upload claimed) {
    Work.onRollback(() => uploads.save(upload, expected: .claimed));
    return Pass(claimed);
  }

  /// Gives the problem of a claim of the [upload] for the [purpose], or `null` if the upload is ready to claim.
  static IssueKind? _claimProblem(Upload upload, String purpose) => switch (upload) {
    Upload(purpose: final other) when other != purpose => UploadPurposeMismatch(purpose, other),
    Upload(state: UploadState.claimed) => UploadAlreadyClaimed(upload.id),
    Upload(state: UploadState.ready) => null,
    Upload(:final state) => UploadNotReady(upload.id, state.name),
  };

  /// Gives the upload [uploadId] of the [subject] that did not expire.
  ///
  /// If the store fails, gives its issues. Then the reply is not `404`: see `_rejectOwned`.
  Future<Checked<Upload>> _owned(
    UploadStore uploads,
    IssuePath at,
    UploadId uploadId, {
    required String subject,
  }) async => switch (await uploads.find(uploadId)) {
    Pass(value: final upload?) when upload.subject == subject && clock().isBefore(upload.expiresAt) => Pass(upload),
    Pass() => Fail(Issues.single(UploadNotFound(uploadId), at: at)),
    Fail(:final issues) => Fail(issues),
  };

  Future<Checked<Upload>> _move(UploadStore uploads, UploadId uploadId, UploadState state, {String? reason}) async {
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
    if (purpose == null) return _unknownPurpose();
    if (purpose.who?.call(ctx) case Fail(:final issues)) return Reply.reject(issues);
    final contentType = mediaTypeOf(incoming.contentType);
    if (Issues.tryOf(_problems(incoming, purpose, contentType)) case final found?) return Reply.reject(found);
    final now = _uploads.clock();
    final upload = _uploadOf(incoming, ctx, purpose: purpose, contentType: contentType!, now: now);
    return switch (await _store.open(upload, expiresAt: now.add(_uploads.ticketTtl))) {
      Pass(value: final ticket) => Reply.created(
        outgoingUploadTicket.of(ticket),
        location: Uri(path: '/uploads/${ticket.uploadId}'),
      ),
      Fail(:final issues) => Reply.reject(issues),
    };
  }

  /// Gives the reply for a purpose that the app does not know.
  Reply _unknownPurpose() => Reply.fail(
    NotOneOf(_uploads.purposes.byName.keys.toList()),
    at: IssuePath.body / 'purpose',
  );

  /// Gives the problems of the [incoming] request for the [purpose]: a type that it does not accept, or a size that
  /// is too large. The [contentType] is the media type of the request, or `null`.
  static List<Issue> _problems(IncomingUploadRequest incoming, UploadPurpose purpose, String? contentType) => [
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

  /// Gives the new pending upload of the [incoming] request at [now], for the subject of the [ctx].
  Upload _uploadOf(
    IncomingUploadRequest incoming,
    RequestContext ctx, {
    required UploadPurpose purpose,
    required String contentType,
    required DateTime now,
  }) => Upload(
    id: UploadId(_uploads._newId()),
    purpose: incoming.purpose,
    subject: ctx.identity!.subject,
    contentType: contentType,
    size: incoming.size,
    sha256: incoming.sha256,
    createdAt: now,
    expiresAt: now.add(purpose.ttl),
  );
}

/// Gives the state of an upload: `GET /uploads/{uploadId}`.
final class _GetHandler<D> extends ActionHandler<String> {
  _GetHandler(this._uploads, this._store);

  final Uploads<D> _uploads;
  final UploadStore _store;

  @override
  Future<Reply> handle(String uploadId, RequestContext ctx) async => switch (await _uploads._owned(
    _store,
    IssuePath.path / 'uploadId',
    UploadId(uploadId),
    subject: ctx.identity!.subject,
  )) {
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
  Future<Reply> handle(String id, RequestContext ctx) async {
    final uploadId = UploadId(id);
    final at = IssuePath.path / 'uploadId';
    final owned = await _uploads._owned(_store, at, uploadId, subject: ctx.identity!.subject);
    if (owned case Fail(:final issues)) return _rejectOwned(issues);
    final upload = owned.valueOrNull!;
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
    return _ready(upload);
  }

  /// Saves the received [upload] as ready, and gives the reply.
  ///
  /// If another request changed the upload after the read, the reply has the upload as the store has it now.
  Future<Reply> _ready(Upload upload) async {
    final ready = upload.withState(.ready);
    return switch (await _store.save(ready, expected: .pending)) {
      Pass() => Reply.ok(outgoingUpload.of(ready)),
      Fail(:final issues) when issues.any((issue) => issue.kind is Conflict) => switch (await _store.find(upload.id)) {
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
    .reject(issues, status: issues.any((issue) => issue.kind is UploadNotFound) ? 404 : null);
