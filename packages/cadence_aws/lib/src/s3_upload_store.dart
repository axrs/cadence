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
  String objectKey(String uploadId) => '${prefix}objects/$uploadId';

  /// The key that the presigned URL of the upload [uploadId] writes.
  String _pendingKey(String uploadId) => '${prefix}pending/$uploadId';

  String _recordKey(String uploadId) => '${prefix}records/$uploadId.json';

  @override
  Future<Checked<UploadTicket>> open(Upload upload, {required DateTime expiresAt}) async {
    if (await save(upload) case Fail(:final issues)) return Fail(issues);
    final now = (_clock ?? DateTime.now)();
    var expires = expiresAt.difference(now);
    if (expires > const Duration(days: 7)) expires = const Duration(days: 7);
    if (expires < const Duration(seconds: 1)) expires = const Duration(seconds: 1);
    final headers = {
      'content-type': upload.contentType,
      if (upload.sha256 case final hex?) 'x-amz-checksum-sha256': base64Encode(_bytesOf(hex)),
    };
    final Uri url;
    switch (client.presign(
      'PUT',
      bucket,
      _pendingKey(upload.id),
      expires: expires,
      headers: {...headers, 'content-length': '${upload.size}'},
    )) {
      case Pass(:final value):
        url = value;
      case Fail(:final issues):
        return Fail(issues);
    }
    return Pass(
      UploadTicket(uploadId: upload.id, url: url, headers: headers, expiresAt: expiresAt, maxBytes: upload.size),
    );
  }

  @override
  Future<Checked<Upload?>> find(String uploadId) async {
    if (!_safe(uploadId)) return const Pass(null);
    switch (await client.send('GET', bucket, _recordKey(uploadId))) {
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
  static Checked<Upload?> _uploadOf(String uploadId, List<int> bytes) {
    final Object? record;
    try {
      record = jsonDecode(utf8.decode(bytes));
    } on FormatException catch (error) {
      return Fail(Issues.single(Unexpected('The record of $uploadId is not JSON: ${error.message}')));
    }
    if (record is! Map<String, Object?>) {
      return Fail(Issues.single(Unexpected('The record of $uploadId is not a JSON object')));
    }
    return switch (Upload.fromRecord(record)) {
      Pass(:final value) => Pass(value),
      Fail(:final issues) => Fail(issues),
    };
  }

  @override
  Future<Checked<bool>> received(String uploadId) async {
    final Upload upload;
    switch (await find(uploadId)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: null):
        return const Pass(false);
      case Pass(value: final found?):
        upload = found;
    }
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
    // Copy the bytes to a key that no presigned URL writes. Then a second `PUT` cannot change them. The copy
    // replaces the metadata. Thus the object has the type that the server checked, and no header that the uploader
    // added with no signature, for example `Content-Disposition`.
    final copied = await client.send(
      'PUT',
      bucket,
      objectKey(uploadId),
      headers: {
        'x-amz-copy-source': Uri.encodeFull('/$bucket/${_pendingKey(uploadId)}'),
        'x-amz-metadata-directive': 'REPLACE',
        'content-type': upload.contentType,
      },
    );
    if (copied case Fail(:final issues)) return Fail(issues);
    // S3 can answer a copy with `200` and an error in the body. Delete the pending bytes only after a check of the
    // object.
    switch (await _sizeOf(objectKey(uploadId))) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value) when value != '${upload.size}':
        return Fail(Issues.single(UpstreamFailed('s3', cause: 'The copy of $uploadId did not make the object')));
      case Pass():
    }
    if (await client.send('DELETE', bucket, _pendingKey(uploadId)) case Fail(:final issues)) return Fail(issues);
    return const Pass(true);
  }

  /// Gives the `content-length` of the object at [key], or `null` if there is no object.
  Future<Checked<String?>> _sizeOf(String key) async => switch (await client.send('HEAD', bucket, key)) {
    Fail(:final issues) => Fail(issues),
    Pass(value: S3Response(status: 404)) => const Pass(null),
    Pass(value: final response) => Pass(response.headers['content-length'] ?? ''),
  };

  @override
  Future<Checked<void>> save(Upload upload, {UploadState? expected}) async {
    String? etag;
    if (expected != null) {
      switch (await client.send('GET', bucket, _recordKey(upload.id))) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(value: final response):
          final state = response.status == 404 ? null : _uploadOf(upload.id, response.bytes).valueOrNull?.state;
          if (state != expected) return Fail(Issues.single(const Conflict(reason: 'upload_state')));
          etag = response.headers['etag'];
      }
    }
    // With `If-Match`, S3 keeps the record only if no other request changed it after the read.
    final saved = await client.send(
      'PUT',
      bucket,
      _recordKey(upload.id),
      headers: {'content-type': 'application/json', 'if-match': ?etag},
      body: utf8.encode(jsonEncode(upload.toRecord())),
    );
    return switch (saved) {
      Pass() => Checked.ok,
      Fail(:final issues)
          when issues.any(
            (issue) => issue.kind is UpstreamFailed && (issue.kind as UpstreamFailed).upstreamStatus == 412,
          ) =>
        Fail(
          Issues.single(const Conflict(reason: 'upload_state')),
        ),
      Fail(:final issues) => Fail(issues),
    };
  }

  /// Whether the [uploadId] is safe in a key: letters, digits and `_` only.
  static bool _safe(String uploadId) => RegExp(r'^[A-Za-z0-9_]{1,100}$').hasMatch(uploadId);

  static List<int> _bytesOf(String hex) => [
    for (var i = 0; i + 1 < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16),
  ];
}
