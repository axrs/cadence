/// The upload store of S3.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_uploads/cadence_uploads.dart';

import 's3_client.dart';

/// Keeps the uploads in an S3 bucket. The client sends the bytes straight to S3 with a presigned `PUT`.
///
/// - The client sends the bytes of an upload to `<prefix>pending/<uploadId>`.
/// - When the bytes are there, [received] copies them to `<prefix>objects/<uploadId>`, the [objectKey], and deletes
///   the pending object. No presigned URL writes to that key.
/// - The record of an upload is JSON at `<prefix>records/<uploadId>.json`.
///
/// The presigned URL signs the `content-type`, the `content-length` and, if the ticket has a SHA-256, the
/// `x-amz-checksum-sha256` header. Thus S3 refuses a different type, size or content. The URL expires with the
/// ticket, and at most after seven days.
///
/// S3 accepts a presigned URL more than one time, until it expires. A second `PUT` after the copy writes only to
/// the pending key, so the bytes that the app checked and claims do not change.
final class S3UploadStore implements UploadStore {
  /// Makes the store on the [bucket]. The [prefix] goes before each key, for example `shop/`.
  const S3UploadStore({required this.client, required this.bucket, this.prefix = '', DateTime Function()? clock})
    : _clock = clock;

  /// The client of the root.
  final S3Client client;

  /// The name of the bucket.
  final String bucket;

  /// The text before each key.
  final String prefix;

  final DateTime Function()? _clock;

  /// The key of the bytes of the upload [uploadId] after [received] gives `true`. Read the bytes from this key.
  String objectKey(UploadId uploadId) => '${prefix}objects/$uploadId';

  /// The key that the presigned URL of the upload [uploadId] writes.
  String _pendingKey(UploadId uploadId) => '${prefix}pending/$uploadId';

  String _recordKey(UploadId uploadId) => '${prefix}records/$uploadId.json';

  @override
  Future<Checked<UploadTicket>> open(Upload upload, {required DateTime expiresAt}) async {
    if (await save(upload) case Fail(:final issues)) return Fail(issues);
    final expires = _clamped(expiresAt.difference((_clock ?? DateTime.now)()));
    final headers = {
      'content-type': upload.contentType,
      if (upload.sha256 case final hex?) 'x-amz-checksum-sha256': base64Encode(_bytesOf(hex)),
    };
    final presigned = client.presign(
      bucket,
      _pendingKey(upload.id),
      method: 'PUT',
      expires: expires,
      headers: {...headers, 'content-length': '${upload.size}'},
    );
    return presigned.map(
      (url) =>
          UploadTicket(uploadId: upload.id, url: url, headers: headers, expiresAt: expiresAt, maxBytes: upload.size),
    );
  }

  /// Gives the [expires] time of a presigned URL in the range that S3 accepts: from 1 second to 7 days.
  static Duration _clamped(Duration expires) {
    if (expires > const Duration(days: 7)) return const Duration(days: 7);
    if (expires < const Duration(seconds: 1)) return const Duration(seconds: 1);
    return expires;
  }

  @override
  Future<Checked<Upload?>> find(UploadId uploadId) async {
    if (!isUploadId(uploadId)) return const Pass(null);
    switch (await client.send(bucket, _recordKey(uploadId), method: 'GET')) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: S3Response(status: 404)):
        return const Pass(null);
      case Pass(value: final response):
        return _uploadOf(uploadId, response.bytes);
    }
  }

  /// Reads the record [bytes] of the upload [uploadId]. If the record is not a JSON object, gives a `Fail` with
  /// `Unexpected`. This method does not throw.
  static Checked<Upload?> _uploadOf(UploadId uploadId, List<int> bytes) {
    final Object? record;
    try {
      record = jsonDecode(utf8.decode(bytes));
    } on FormatException catch (error) {
      return Fail(Issues.single(Unexpected('The record of $uploadId is not JSON: ${error.message}')));
    }
    if (record is! Map<String, Object?>) {
      return Fail(Issues.single(Unexpected('The record of $uploadId is not a JSON object')));
    }
    return switch (UploadJson.fromRecord(record)) {
      Pass(:final value) => Pass(value),
      Fail(:final issues) => Fail(issues),
    };
  }

  @override
  Future<Checked<bool>> received(UploadId uploadId) async {
    final found = await find(uploadId);
    if (found case Fail(:final issues)) return Fail(issues);
    final upload = found.valueOrNull;
    if (upload == null) return const Pass(false);
    switch (await _sizeOf(objectKey(uploadId))) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final size?):
        return Pass(size == '${upload.size}');
      case Pass(value: null):
    }
    switch (await _sizeOf(_pendingKey(uploadId))) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final size) when size != '${upload.size}':
        return const Pass(false);
      case Pass():
    }
    return _moved(upload);
  }

  /// Copies the pending bytes of the [upload] to its object, checks the object, and then deletes the pending bytes.
  ///
  /// S3 can answer a copy with `200` and an error in the body. Thus the method deletes the pending bytes only after
  /// a check of the object.
  Future<Checked<bool>> _moved(Upload upload) async {
    final uploadId = upload.id;
    if (await _copy(upload) case Fail(:final issues)) return Fail(issues);
    switch (await _sizeOf(objectKey(uploadId))) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value) when value != '${upload.size}':
        return Fail(Issues.single(UpstreamFailed('s3', cause: 'The copy of $uploadId did not make the object')));
      case Pass():
    }
    return (await client.send(bucket, _pendingKey(uploadId), method: 'DELETE')).map((_) => true);
  }

  /// Copies the pending bytes of the [upload] to a key that no presigned URL writes.
  ///
  /// Then a second `PUT` cannot change them. The copy replaces the metadata. Thus the object has the type that the
  /// server checked, and no header that the uploader added with no signature, for example `Content-Disposition`.
  Future<Checked<S3Response>> _copy(Upload upload) => client.send(
    bucket,
    objectKey(upload.id),
    method: 'PUT',
    headers: {
      'x-amz-copy-source': Uri.encodeFull('/$bucket/${_pendingKey(upload.id)}'),
      'x-amz-metadata-directive': 'REPLACE',
      'content-type': upload.contentType,
    },
  );

  /// Gives the `content-length` of the object at [key], or `null` if there is no object.
  Future<Checked<String?>> _sizeOf(String key) async => switch (await client.send(bucket, key, method: 'HEAD')) {
    Fail(:final issues) => Fail(issues),
    Pass(value: S3Response(status: 404)) => const Pass(null),
    Pass(value: final response) => Pass(response.headers['content-length'] ?? ''),
  };

  @override
  Future<Checked<void>> save(Upload upload, {UploadState? expected}) async {
    final read = expected == null ? const Pass<String?>(null) : await _etagFor(upload, expected);
    if (read case Fail(:final issues)) return Fail(issues);
    // With `If-Match`, S3 keeps the record only if no other request changed it after the read.
    final saved = await client.send(
      bucket,
      _recordKey(upload.id),
      method: 'PUT',
      headers: {'content-type': 'application/json', 'if-match': ?read.valueOrNull},
      body: utf8.encode(jsonEncode(UploadJson.toRecord(upload))),
    );
    return switch (saved) {
      Pass() => Checked.ok,
      Fail(:final issues) when _preconditionFailed(issues) => Fail(
        Issues.single(const Conflict(reason: 'upload_state')),
      ),
      Fail(:final issues) => Fail(issues),
    };
  }

  /// Reads the record of the [upload], and gives its `ETag`.
  ///
  /// If the state of the record is not [expected], the result is a `Fail` with `Conflict`.
  Future<Checked<String?>> _etagFor(Upload upload, UploadState expected) async {
    final read = await client.send(bucket, _recordKey(upload.id), method: 'GET');
    return read.andThen((response) {
      final state = response.status == 404 ? null : _uploadOf(upload.id, response.bytes).valueOrNull?.state;
      if (state != expected) return Fail(Issues.single(const Conflict(reason: 'upload_state')));
      return Pass(response.headers['etag']);
    });
  }

  /// `true` if S3 refused the write with `412`: another request changed the record after the read.
  static bool _preconditionFailed(Issues issues) => issues.any(
    (issue) => issue.kind is UpstreamFailed && (issue.kind as UpstreamFailed).upstreamStatus == 412,
  );

  static List<int> _bytesOf(String hex) => [
    for (var i = 0; i + 1 < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16),
  ];
}
