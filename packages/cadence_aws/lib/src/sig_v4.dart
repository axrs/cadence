/// AWS Signature Version 4, on top of `crypto`.
library;

import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'aws_credentials.dart';

/// The SHA-256 of an empty payload, in hex.
const emptyPayloadSha256 = 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855';

/// The payload hash of a presigned S3 URL. The signature does not include the body.
const unsignedPayload = 'UNSIGNED-PAYLOAD';

const _algorithm = 'AWS4-HMAC-SHA256';

/// Signs the requests to one AWS service in one region with Signature Version 4.
///
/// - [signHeaders] signs a request with the `authorization` header. DynamoDB and S3 use it.
/// - [presign] signs a URL with its query parameters. A client of S3 can use the URL with no credentials.
///
/// The signer does no I/O and does not throw. It does not read the clock: give the time of each signature.
final class SigV4 {
  /// Makes a signer for the [service], for example `dynamodb` or `s3`, in the [region].
  const SigV4(this.credentials, {required this.region, required this.service});

  /// The credentials that sign the requests.
  final AwsCredentials credentials;

  /// The region, for example `us-east-1`.
  final String region;

  /// The name of the service in the scope of the signature, for example `dynamodb`.
  final String service;

  /// Gives the headers that sign a request: `authorization`, `x-amz-date` and, for temporary credentials,
  /// `x-amz-security-token`.
  ///
  /// The signature includes the `host` of the [url] and each of the [headers]. Send the [headers] and the result
  /// with the request. Give the [body], or its SHA-256 in hex as [payloadSha256]. If [contentSha256] is `true`, the
  /// result also has `x-amz-content-sha256`, which S3 requires. Its default is `true` for the service `s3` only.
  Map<String, String> signHeaders({
    required String method,
    required Uri url,
    required DateTime at,
    Map<String, String> headers = const {},
    List<int>? body,
    String? payloadSha256,
    bool? contentSha256,
  }) {
    final payload = payloadSha256 ?? (body == null ? emptyPayloadSha256 : '${sha256.convert(body)}');
    final time = amzDate(at);
    final added = {
      'x-amz-date': time,
      if (contentSha256 ?? (service == 's3')) 'x-amz-content-sha256': payload,
      'x-amz-security-token': ?credentials.sessionToken,
    };
    final signed = _canonicalHeaders(url, {...headers, ...added});
    final canonical = canonicalRequest(
      method: method,
      url: url,
      query: _queryOf(url),
      headers: signed,
      payloadSha256: payload,
    );
    return {...added, 'authorization': _authorization(signed.keys.join(';'), _signature(canonical, time), time)};
  }

  /// Gives the value of the header `authorization` for the signed header [names] and the [signature] at [time].
  String _authorization(String names, String signature, String time) =>
      '$_algorithm Credential=${credentials.accessKeyId}/${_scope(time)}, SignedHeaders=$names, '
      'Signature=$signature';

  /// Gives the [url] with the query parameters of a presigned request, for [expires] from the time [at].
  ///
  /// The signature includes the `host` of the [url] and each of the [headers]. The client must send these headers
  /// with the same values. The signature does not include the body. AWS allows a maximum [expires] of seven days.
  Uri presign({
    required String method,
    required Uri url,
    required DateTime at,
    required Duration expires,
    Map<String, String> headers = const {},
  }) {
    final time = amzDate(at);
    final signed = _canonicalHeaders(url, headers);
    final query = [
      ..._queryOf(url),
      ('X-Amz-Algorithm', _algorithm),
      ('X-Amz-Credential', '${credentials.accessKeyId}/${_scope(time)}'),
      ('X-Amz-Date', time),
      ('X-Amz-Expires', '${expires.inSeconds}'),
      if (credentials.sessionToken case final token?) ('X-Amz-Security-Token', token),
      ('X-Amz-SignedHeaders', signed.keys.join(';')),
    ];
    final canonical = canonicalRequest(
      method: method,
      url: url,
      query: query,
      headers: signed,
      payloadSha256: unsignedPayload,
    );
    final all = [...query, ('X-Amz-Signature', _signature(canonical, time))];
    return url.replace(query: _canonicalQuery(all));
  }

  /// Gives the canonical request: the first step of the signature.
  ///
  /// The [headers] must have lowercase names, trimmed values and the order of their names.
  String canonicalRequest({
    required String method,
    required Uri url,
    required List<(String, String)> query,
    required Map<String, String> headers,
    required String payloadSha256,
  }) => [
    method.toUpperCase(),
    _canonicalPath(url),
    _canonicalQuery(query),
    ...headers.entries.map((header) => '${header.key}:${header.value}'),
    '',
    headers.keys.join(';'),
    payloadSha256,
  ].join('\n');

  /// Gives the text that the signing key signs, for the [canonical] request at the time [amzTime].
  String stringToSign(String canonical, String amzTime) =>
      [_algorithm, amzTime, _scope(amzTime), '${sha256.convert(utf8.encode(canonical))}'].join('\n');

  /// Gives the signing key of the [date], in the form `yyyyMMdd`.
  List<int> signingKey(String date) {
    List<int> mac(List<int> key, String data) => Hmac(sha256, key).convert(utf8.encode(data)).bytes;
    final day = mac(utf8.encode('AWS4${credentials.secretAccessKey}'), date);
    return mac(mac(mac(day, region), service), 'aws4_request');
  }

  String _signature(String canonical, String time) =>
      '${Hmac(sha256, signingKey(time.substring(0, 8))).convert(utf8.encode(stringToSign(canonical, time)))}';

  String _scope(String time) => '${time.substring(0, 8)}/$region/$service/aws4_request';

  String _canonicalPath(Uri url) {
    if (url.pathSegments.isEmpty) return '/';
    // S3 encodes each segment one time. Each other service encodes each segment two times.
    final segments = url.pathSegments.map((segment) {
      final once = awsEncode(segment);
      return service == 's3' ? once : awsEncode(once);
    });
    return '/${segments.join('/')}';
  }

  static List<(String, String)> _queryOf(Uri url) => [
    for (final MapEntry(:key, :value) in url.queryParametersAll.entries)
      for (final item in value) (key, item),
  ];

  static String _canonicalQuery(List<(String, String)> query) {
    final encoded = [for (final (key, value) in query) (awsEncode(key), awsEncode(value))]
      ..sort((a, b) => a.$1 == b.$1 ? a.$2.compareTo(b.$2) : a.$1.compareTo(b.$1));
    return encoded.map((pair) => '${pair.$1}=${pair.$2}').join('&');
  }

  static Map<String, String> _canonicalHeaders(Uri url, Map<String, String> headers) {
    final all = {'host': url.hasPort && !_defaultPort(url) ? '${url.host}:${url.port}' : url.host};
    for (final MapEntry(:key, :value) in headers.entries) {
      all[key.toLowerCase()] = value.trim().replaceAll(_spaces, ' ');
    }
    final names = all.keys.toList()..sort();
    return {for (final name in names) name: all[name]!};
  }

  /// The white space in the value of a header. The canonical form has one space for each run.
  static final _spaces = RegExp(r'\s+');

  static bool _defaultPort(Uri url) =>
      (url.scheme == 'https' && url.port == 443) || (url.scheme == 'http' && url.port == 80);
}

/// Gives the time [at] in the form of `x-amz-date`, for example `20150830T123600Z`.
String amzDate(DateTime at) {
  final utc = at.toUtc();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${utc.year.toString().padLeft(4, '0')}${two(utc.month)}${two(utc.day)}'
      'T${two(utc.hour)}${two(utc.minute)}${two(utc.second)}Z';
}

/// Encodes the [text] as AWS requires: each byte that is not `A-Z`, `a-z`, `0-9`, `-`, `_`, `.` or `~` becomes `%XY`.
String awsEncode(String text) {
  final out = StringBuffer();
  for (final byte in utf8.encode(text)) {
    final unreserved =
        (byte >= 0x41 && byte <= 0x5a) ||
        (byte >= 0x61 && byte <= 0x7a) ||
        (byte >= 0x30 && byte <= 0x39) ||
        byte == 0x2d ||
        byte == 0x5f ||
        byte == 0x2e ||
        byte == 0x7e;
    out.write(unreserved ? String.fromCharCode(byte) : '%${byte.toRadixString(16).toUpperCase().padLeft(2, '0')}');
  }
  return out.toString();
}
