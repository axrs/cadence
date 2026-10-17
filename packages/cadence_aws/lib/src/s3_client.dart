/// A small client of the S3 API, signed with `SigV4`.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'aws_credentials.dart';
import 'sig_v4.dart';

/// The answer of S3 to one call.
final class S3Response {
  /// Makes the answer.
  const S3Response(this.status, this.headers, this.bytes);

  /// The status, for example `200`, or `404` if the object is not there.
  final int status;

  /// The headers, with lowercase names.
  final Map<String, String> headers;

  /// The body.
  final List<int> bytes;
}

/// Calls S3 over HTTP, and presigns URLs. The client does not use an AWS SDK.
///
/// Keep one client in the root of the app. It holds a pool of connections.
final class S3Client {
  /// Makes a client that signs each call with the [signer] and sends it to the [endpoint].
  ///
  /// The service of the [signer] must be `s3`. If [pathStyle] is `true`, the URL of an object is
  /// `<endpoint>/<bucket>/<key>`, as a local S3 server needs. Else, it is `<bucket>.<endpoint host>/<key>`.
  S3Client({
    required this.signer,
    required this.endpoint,
    this.pathStyle = false,
    DateTime Function()? clock,
    HttpClient? http,
  }) : _clock = clock ?? DateTime.now,
       _http = http ?? HttpClient();

  /// Makes a client from the credentials and the region in the [environment].
  ///
  /// The endpoint is `AWS_ENDPOINT_URL_S3`, with path-style URLs, else `https://s3.<region>.amazonaws.com`. If a
  /// variable is missing, the result is a `Fail` with each missing variable.
  static Checked<S3Client> fromEnvironment([Map<String, String>? environment]) {
    final values = environment ?? Platform.environment;
    final credentials = AwsCredentials.fromEnvironment(values);
    final region = AwsCredentials.regionFromEnvironment(values);
    switch ((credentials, region)) {
      case (Pass(value: final keys), Pass(value: final name)):
        final signer = SigV4(keys, region: name, service: 's3');
        return switch (values['AWS_ENDPOINT_URL_S3']) {
          final url? when url.isNotEmpty => Pass(S3Client(signer: signer, endpoint: Uri.parse(url), pathStyle: true)),
          _ => Pass(S3Client(signer: signer, endpoint: Uri.parse('https://s3.$name.amazonaws.com'))),
        };
      case _:
        final issues = [...?credentials.issuesOrNull, ...?region.issuesOrNull];
        return Fail(Issues.of(issues.first, issues.skip(1)));
    }
  }

  /// The signer of each call.
  final SigV4 signer;

  /// The address of S3.
  final Uri endpoint;

  /// Whether the bucket is in the path of the URL.
  final bool pathStyle;

  final DateTime Function() _clock;
  final HttpClient _http;

  /// The URL of the object [key] in the [bucket].
  Uri objectUrl(String bucket, String key) {
    final segments = key.isEmpty ? const <String>[] : key.split('/');
    return pathStyle
        ? endpoint.replace(pathSegments: [...endpoint.pathSegments.where((s) => s.isNotEmpty), bucket, ...segments])
        : endpoint.replace(host: '$bucket.${endpoint.host}', pathSegments: segments);
  }

  /// Sends the [method] to the object [key] in the [bucket], with the [headers] and the [body].
  ///
  /// The result is a `Pass` for a status below 300 and for `404`. Each other status gives a `Fail` with
  /// `UpstreamFailed('s3')`, and a failed connection too. This method does not throw.
  Future<Checked<S3Response>> send(
    String method,
    String bucket,
    String key, {
    Map<String, String> headers = const {},
    List<int>? body,
  }) async {
    final url = objectUrl(bucket, key);
    final signed = signer.signHeaders(method: method, url: url, at: _clock(), headers: headers, body: body ?? const []);
    try {
      final request = await _http.openUrl(method, url);
      for (final MapEntry(:key, :value) in {...headers, ...signed}.entries) {
        request.headers.set(key, value, preserveHeaderCase: true);
      }
      if (body != null) {
        request.contentLength = body.length;
        request.add(body);
      }
      final response = await request.close();
      final bytes = await response.fold(<int>[], (all, chunk) => all..addAll(chunk));
      final answer = <String, String>{};
      response.headers.forEach((name, values) => answer[name.toLowerCase()] = values.join(','));
      final result = S3Response(response.statusCode, answer, bytes);
      if (result.status < 300 || result.status == 404) return Pass(result);
      return Fail(
        Issues.single(
          UpstreamFailed('s3', cause: String.fromCharCodes(bytes.take(500)), upstreamStatus: result.status),
        ),
      );
    } on Object catch (error) {
      return Fail(Issues.single(UpstreamFailed('s3', cause: error)));
    }
  }

  /// Gives a presigned URL for the [method] on the object [key] in the [bucket], for [expires] from now.
  ///
  /// The client must send each of the [headers] with the same value.
  Uri presign(
    String method,
    String bucket,
    String key, {
    required Duration expires,
    Map<String, String> headers = const {},
  }) => signer.presign(method: method, url: objectUrl(bucket, key), at: _clock(), expires: expires, headers: headers);

  /// Closes the connections of the client. Do not call [send] after this method.
  void close() => _http.close(force: true);
}
