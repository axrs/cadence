/// The upload store of S3.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_uploads/cadence_uploads.dart';

import 's3_client.dart';

/// Keeps the uploads in an S3 bucket. The client sends the bytes straight to S3 with a presigned `PUT`.
///
/// - The bytes of an upload go to `<prefix>pending/<uploadId>`.
/// - The record of an upload is JSON at `<prefix>records/<uploadId>.json`.
///
/// The presigned URL signs the `content-type`, the `content-length` and, if the ticket has a SHA-256, the
/// `x-amz-checksum-sha256` header. Thus S3 refuses a different type, size or content. The URL expires with the
/// ticket, and at most after seven days. [received] checks that the object is there with the size of the ticket.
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

  /// The key of the bytes of the upload [uploadId].
  String objectKey(String uploadId) => '${prefix}pending/$uploadId';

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
    final url = client.presign(
      'PUT',
      bucket,
      objectKey(upload.id),
      expires: expires,
      headers: {...headers, 'content-length': '${upload.size}'},
    );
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
        return switch (Upload.fromRecord(jsonDecode(utf8.decode(response.bytes)) as Map<String, Object?>)) {
          Pass(:final value) => Pass(value),
          Fail(:final issues) => Fail(issues),
        };
    }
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
    return switch (await client.send('HEAD', bucket, objectKey(uploadId))) {
      Fail(:final issues) => Fail(issues),
      Pass(value: S3Response(status: 404)) => const Pass(false),
      Pass(value: final response) => Pass(response.headers['content-length'] == '${upload.size}'),
    };
  }

  @override
  Future<Checked<void>> save(Upload upload) async {
    final saved = await client.send(
      'PUT',
      bucket,
      _recordKey(upload.id),
      headers: const {'content-type': 'application/json'},
      body: utf8.encode(jsonEncode(upload.toRecord())),
    );
    return switch (saved) {
      Pass() => Checked.ok,
      Fail(:final issues) => Fail(issues),
    };
  }

  /// Whether the [uploadId] is safe in a key: letters, digits and `_` only.
  static bool _safe(String uploadId) => RegExp(r'^[A-Za-z0-9_]{1,100}$').hasMatch(uploadId);

  static List<int> _bytesOf(String hex) => [
    for (var i = 0; i + 1 < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16),
  ];
}
