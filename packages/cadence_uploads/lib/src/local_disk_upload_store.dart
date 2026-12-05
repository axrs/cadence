/// An upload store on the local disk, for development.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:crypto/crypto.dart';

import 'owner_only.dart';
import 'upload.dart';
import 'upload_id.dart';
import 'upload_issues.dart';
import 'upload_store.dart';

/// `PUT /_uploads/{uploadId}`: takes the bytes of an upload for a `LocalDiskUploadStore`.
///
/// The route is for development only: `App.build` refuses it in production. The interceptor of the store answers
/// the request. The handler does not run.
const putLocalUpload = Endpoint(
  name: 'PutLocalUpload',
  method: HttpMethod.put,
  path: '/_uploads/:uploadId',
  incoming: RequestContract(name: 'IncomingLocalUpload', read: _readId),
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'the store takes the bytes of an upload one time only'),
  description: 'Take the bytes of an upload, for the local disk store.',
  responses: {
    200: ResponseSpec.empty(),
    404: ResponseSpec.problem(issues: {UploadNotFound.info}),
  },
  issues: {AuthenticationInvalid.info, UnsupportedMediaType.info, Inconsistent.info, UploadNotFound.info},
);

Checked<String> _readId(RequestReader reader) {
  final id = reader.path('uploadId', const TextRule(minLength: 1, maxLength: maxUploadIdLength));
  return reader.build(() => id.value);
}

/// Keeps the uploads in a directory of the local disk, and takes their bytes through the app.
///
/// The operator of the server chooses the directory. The store keeps its data in three directories in it:
/// `records`, `objects` and `tmp`. Only the user of the process can open them. The mode is `0700` on POSIX. On
/// Windows, the access rule gives full control to that user only. Each file of an upload has the mode `0600` on POSIX.
///
/// The URL of a ticket has an HMAC-SHA256 signature of the id and the expiry time, made with the `secret`. Add
/// [route] to the routes of the app, and [interceptor] to its interceptors. Use this store for development only.
final class LocalDiskUploadStore implements UploadStore {
  LocalDiskUploadStore._({
    required this.directory,
    required List<int> secret,
    required this.baseUri,
    required DateTime Function() clock,
  }) : _secret = secret,
       _clock = clock;

  /// Opens the store in the [directory], and makes its directories if they do not exist.
  ///
  /// The [baseUri] is the address of the app, for example `http://localhost:8080`. The [secret] signs the URLs of
  /// the tickets: give 32 random bytes or more. If a directory cannot be made or its permissions cannot be set,
  /// gives a `Fail` with `Unavailable`. This method does not throw.
  ///
  /// [baseUrl] is the old name of [baseUri]. If you give neither, the result is a `Fail` with `Required`.
  static Future<Checked<LocalDiskUploadStore>> create({
    required String directory,
    required List<int> secret,
    Uri? baseUri,
    @Deprecated('Use baseUri. This name goes away in a later version.') Uri? baseUrl,
    DateTime Function()? clock,
  }) async {
    final base = baseUri ?? baseUrl;
    if (base == null) return Fail(Issues.single(const Required(), at: IssuePath.root / 'baseUri'));
    if (secret.length < _minSecretBytes) return Fail(Issues.single(_shortSecret, at: IssuePath.root / 'secret'));
    final root = Directory(directory);
    for (final name in const ['records', 'objects', 'tmp']) {
      final child = Directory('${root.path}${Platform.pathSeparator}$name');
      try {
        await child.create(recursive: true);
      } on Object catch (error) {
        return Fail(Issues.single(Unexpected('${child.path} was not made: $error')));
      }
      if (await ownerOnlyDirectory(child) case Fail(:final issues)) return Fail(issues);
    }
    final now = clock ?? () => DateTime.now().toUtc();
    return Pass(LocalDiskUploadStore._(directory: root, secret: List.unmodifiable(secret), baseUri: base, clock: now));
  }

  /// The directory that the operator chose.
  final Directory directory;

  /// The address of the app. The URL of a ticket starts with it.
  final Uri baseUri;

  /// The old name of [baseUri].
  @Deprecated('Use baseUri. This name goes away in a later version.')
  // The interface names the getter.
  // ignore: match-getter-setter-field-names
  Uri get baseUrl => baseUri;

  final List<int> _secret;
  final DateTime Function() _clock;
  final _random = Random.secure();

  /// The route that takes the bytes of an upload. It is for development only.
  Route<Object?, D> route<D>() => Route<String, D>.of(putLocalUpload, (_) => const _Unused(), devOnly: true);

  /// The interceptor that answers `PutLocalUpload`. It lets each other request go to the next step.
  ///
  /// The codes of the framework in a problem of the interceptor are in the [namespace]. Give the namespace of
  /// `App.build`.
  Interceptor<R> interceptor<R>({String namespace = Problem.defaultNamespace}) => _PutInterceptor<R>(this, namespace);

  File _record(String id) => .new('${directory.path}/records/$id.json');

  File _object(String id) => .new('${directory.path}/objects/$id');

  @override
  Future<Checked<UploadTicket>> open(Upload upload, {required DateTime expiresAt}) async {
    if (await save(upload) case Fail(:final issues)) return Fail(issues);
    final expires = '${expiresAt.millisecondsSinceEpoch}';
    return Pass(
      UploadTicket(
        uploadId: upload.id,
        url: baseUri.replace(
          path: '/_uploads/${upload.id}',
          queryParameters: {'expires': expires, 'signature': _sign(upload.id, expires)},
        ),
        headers: {'content-type': upload.contentType, 'x-content-sha256': ?upload.sha256},
        expiresAt: expiresAt,
        maxBytes: upload.size,
      ),
    );
  }

  @override
  Future<Checked<Upload?>> find(UploadId uploadId) async {
    if (!isUploadId(uploadId)) return const Pass(null);
    try {
      final file = _record(uploadId);
      if (!await file.exists()) return const Pass(null);
      return switch (Upload.fromRecord(jsonDecode(await file.readAsString()) as Map<String, Object?>)) {
        Pass(:final value) => Pass(value),
        Fail(:final issues) => Fail(issues),
      };
    } on Object catch (error) {
      return Fail(Issues.single(Unexpected('The record of $uploadId was not read: $error')));
    }
  }

  @override
  Future<Checked<bool>> received(UploadId uploadId) async {
    if (!isUploadId(uploadId)) return const Pass(false);
    try {
      return Pass(await _object(uploadId).exists());
    } on Object catch (error) {
      return Fail(Issues.single(Unexpected('The bytes of $uploadId were not read: $error')));
    }
  }

  @override
  Future<Checked<void>> save(Upload upload, {UploadState? expected}) => _locked(upload.id, () async {
    if (expected != null) {
      switch (await find(upload.id)) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(:final value) when value?.state != expected:
          return Fail(Issues.single(const Conflict(reason: 'upload_state')));
        case Pass():
      }
    }
    return _write(_record(upload.id), utf8.encode(jsonEncode(upload.toRecord())));
  });

  /// The last action of each upload id that [_locked] runs.
  final _locks = <String, Future<void>>{};

  /// Runs [action] after each earlier action of the [uploadId] in this store.
  ///
  /// Thus the actions of one id do not run at the same time.
  Future<T> _locked<T>(UploadId uploadId, Future<T> Function() action) async {
    final previous = _locks[uploadId];
    final done = Completer<void>();
    final turn = done.future;
    _locks[uploadId] = turn;
    try {
      if (previous != null) await previous;
      return await action();
    } finally {
      done.complete();
      if (identical(_locks[uploadId], turn)) _locks.remove(uploadId)?.ignore();
    }
  }

  /// Gives the pending upload of the URL of a ticket: the path [uploadId] and the [url] with its expiry time and
  /// its signature.
  ///
  /// If the signature is not correct or the URL expired, gives a `Fail` with `AuthenticationInvalid`. If the
  /// upload is not pending, or the store has its bytes, gives a `Fail` with `UploadNotFound`.
  Future<Checked<Upload>> ticketOf(UploadId uploadId, Uri url) async {
    // A query that does not decode has no signature, so the check below refuses it.
    final query = decodeQuery(url).valueOrNull ?? const <String, List<String>>{};
    if (_refusal(uploadId, query) case final reason?) return Fail(Issues.single(AuthenticationInvalid(reason)));
    switch (await find(uploadId)) {
      case Pass(value: final upload?) when upload.state == .pending:
        return switch (await received(uploadId)) {
          Pass(value: false) => Pass(upload),
          Pass() => Fail(Issues.single(UploadNotFound(uploadId))),
          Fail(:final issues) => Fail(issues),
        };
      case Pass():
        return Fail(Issues.single(UploadNotFound(uploadId)));
      case Fail(:final issues):
        return Fail(issues);
    }
  }

  /// Gives the reason to refuse the URL of the [uploadId] with the [query], or `null` if the URL is good.
  ///
  /// The signature must agree with the id and the time, and the time must not be in the past.
  String? _refusal(UploadId uploadId, Map<String, List<String>> query) {
    final expires = query['expires']?.lastOrNull ?? '';
    final signature = query['signature']?.lastOrNull ?? '';
    final until = int.tryParse(expires);
    if (!isUploadId(uploadId) || !constantTimeEquals(utf8.encode(_sign(uploadId, expires)), utf8.encode(signature))) {
      return 'signature';
    }
    if (until == null || _clock().millisecondsSinceEpoch > until) return 'expired';
    return null;
  }

  /// Gives the [type] with no parameters, in lower case, for example `text/csv` for `Text/CSV; charset=utf-8`.
  ///
  /// The check compares the request and the ticket in this same form. Thus a ticket type with parameters agrees with
  /// the same type in the request.
  static String _mediaForm(String type) => type.split(';').first.trim().toLowerCase();

  /// Keeps the [bytes] of the [upload] if the [contentType] and the bytes agree with the ticket.
  ///
  /// Call [ticketOf] before, to check the URL. If the bytes do not agree, gives a `Fail` and keeps nothing.
  Future<Checked<void>> take(Upload upload, String? contentType, List<int> bytes) async {
    final issues = [
      if (contentType == null || _mediaForm(contentType) != _mediaForm(upload.contentType))
        Issue(UnsupportedMediaType(contentType, [upload.contentType])),
      if (bytes.length != upload.size) Issue(const Inconsistent(['size'], 'ticket_size'), at: .body),
      if (upload.sha256 case final expected? when '${sha256.convert(bytes)}' != expected)
        Issue(const Inconsistent(['sha256'], 'ticket_sha256'), at: .body),
    ];
    if (Issues.tryOf(issues) case final found?) return Fail(found);
    // Take the bytes one time only. A second `PUT`, also one that started before the first one ended, cannot change
    // the bytes after the app checked them.
    final mark = File('${directory.path}/records/${upload.id}.taken');
    try {
      await mark.create(exclusive: true);
    } on Object {
      return Fail(Issues.single(UploadNotFound(upload.id)));
    }
    if (await ownerOnlyFile(mark) case Fail(:final issues)) return Fail(issues);
    return _write(_object(upload.id), bytes);
  }

  /// Writes the [bytes] to a new file in `tmp` with the mode `0600`, and then moves it to [target].
  ///
  /// Thus [target] never has a part of the bytes, and never has a mode that other users can read.
  Future<Checked<void>> _write(File target, List<int> bytes) async {
    final temporary = File('${directory.path}/tmp/${_random.nextInt(1 << 32)}-${_random.nextInt(1 << 32)}');
    try {
      await temporary.writeAsBytes(bytes, flush: true);
      if (await ownerOnlyFile(temporary) case Fail(:final issues)) {
        await temporary.delete();
        return Fail(issues);
      }
      await temporary.rename(target.path);
      return Checked.ok;
    } on Object catch (error) {
      return Fail(Issues.single(Unexpected('${target.path} was not written: $error')));
    }
  }

  String _sign(UploadId uploadId, String expires) =>
      '${Hmac(sha256, _secret).convert(utf8.encode('$uploadId\n$expires'))}';
}

/// The handler of `PutLocalUpload`. The interceptor answers the request, so this handler does not run.
final class _Unused extends ActionHandler<String> {
  const _Unused();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => Reply.fail(const NotImplemented('PUT'));
}

/// Answers `PutLocalUpload` with the bytes of the request. Each other request goes to the next step.
final class _PutInterceptor<R> implements Interceptor<R> {
  _PutInterceptor(this._store, this._namespace);

  final LocalDiskUploadStore _store;

  final String _namespace;

  @override
  Future<RawResponse> intercept(Exchange<R> exchange, Next<R> next) async {
    if (exchange.endpoint.name != putLocalUpload.name) return next(exchange);
    final request = exchange.request;
    final id = exchange.pathParameters['uploadId'] ?? '';
    final Upload upload;
    switch (await _store.ticketOf(UploadId(id), request.uri)) {
      case Pass(:final value):
        upload = value;
      case Fail(:final issues):
        return _problem(issues, request.meta.requestId, _namespace);
    }
    // Read no more bytes than the ticket allows. A larger body fails with `PayloadTooLarge`.
    final Checked<void> taken = switch (await request.body.bytes(limit: upload.size)) {
      Pass(value: final bytes) => await _store.take(upload, request.headers.first('content-type'), bytes),
      Fail(:final issues) => Fail(issues),
    };
    return switch (taken) {
      Pass() => const RawResponse(status: 200, headers: Headers.empty(), body: .empty),
      Fail(:final issues) => _problem(issues, request.meta.requestId, _namespace),
    };
  }

  static RawResponse _problem(Issues issues, String requestId, String namespace) {
    final status = issues.any((issue) => issue.kind is UploadNotFound) ? 404 : issues.status;
    return RawResponse(
      status: status,
      headers: Headers.of({'x-request-id': requestId}),
      body: EncodedBody.bytes(
        utf8.encode(jsonEncode(Problem.toData(issues, status: status, requestId: requestId, namespace: namespace))),
        contentType: 'application/problem+json',
      ),
    );
  }
}

/// The minimum length in bytes of the secret that signs an upload.
const _minSecretBytes = 32;

/// The issue of a secret that is shorter than [_minSecretBytes].
const _shortSecret = TooSmall(Bound(measure: .bytes, limit: _minSecretBytes));
