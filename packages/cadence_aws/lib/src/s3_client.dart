/// A small client of the S3 API, signed with `SigV4`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'aws_credentials.dart';
import 'aws_endpoint.dart';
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
  /// The endpoint is `AWS_ENDPOINT_URL_S3` or `AWS_ENDPOINT_URL`, with path-style URLs, else
  /// `https://s3.<region>.amazonaws.com`. The client also trusts the certificates of `AWS_CA_BUNDLE` (see
  /// [AwsEndpoint]). If a variable is missing or the bundle cannot be read, the result is a `Fail` with each issue.
  static Checked<S3Client> fromEnvironment({Map<String, String>? environment}) {
    final values = environment ?? Platform.environment;
    final credentials = AwsCredentials.fromEnvironment(environment: values);
    final region = AwsCredentials.regionFromEnvironment(environment: values);
    final http = AwsEndpoint.httpClient(values);
    switch ((credentials, region, http)) {
      case (Pass(value: final keys), Pass(value: final name), Pass(value: final client)):
        final signer = SigV4(keys, region: name, service: 's3');
        return switch (AwsEndpoint.of(values, 'S3')) {
          final url? => Pass(S3Client(signer: signer, endpoint: url, pathStyle: true, http: client)),
          _ => Pass(S3Client(signer: signer, endpoint: Uri.parse('https://s3.$name.amazonaws.com'), http: client)),
        };
      case _:
        final issues = [...?credentials.issuesOrNull, ...?region.issuesOrNull, ...?http.issuesOrNull];
        return Fail(Issues.of(issues.first, rest: issues.skip(1)));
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

  /// The old name of [objectUri].
  ///
  /// Gives a `Fail` in the same cases as [objectUri].
  @Deprecated('Use objectUri. This name goes away in a later version.')
  Checked<Uri> objectUrl(String bucket, String key) => objectUri(bucket, key);

  /// Gives the URL of the object [key] in the [bucket].
  ///
  /// If a segment of [key] is `.` or `..`, gives a `Fail` with `InvalidFormat` for the format `s3-key`. For S3, `..`
  /// is a part of the key. But a `Uri` removes it, and the request then goes to a different key or bucket. This
  /// method does not throw.
  Checked<Uri> objectUri(String bucket, String key) {
    final segments = key.isEmpty ? const <String>[] : key.split('/');
    if (segments.any((segment) => segment == '.' || segment == '..')) {
      return Fail(Issues.single(const InvalidFormat(Format.pattern('s3-key'))));
    }
    return Pass(
      pathStyle
          ? endpoint.replace(pathSegments: [...endpoint.pathSegments.where((s) => s.isNotEmpty), bucket, ...segments])
          : endpoint.replace(host: '$bucket.${endpoint.host}', pathSegments: segments),
    );
  }

  /// Sends the [method] to the object [key] in the [bucket], with the [headers], the [query] and the [body].
  ///
  /// The result is a `Pass` for a status below 300. It is also a `Pass` for `404` to a `GET`, a `HEAD` or a
  /// `DELETE`. Each other status gives a `Fail` with `UpstreamFailed('s3')`, and a failed connection too. A [key] with
  /// a `.` or `..` segment gives a `Fail` with `InvalidFormat`, and the client sends nothing. This method does not
  /// throw.
  Future<Checked<S3Response>> send(
    String bucket,
    String key, {
    required String method,
    Map<String, String> headers = const {},
    Map<String, String> query = const {},
    List<int>? body,
  }) async {
    final Uri object;
    switch (objectUri(bucket, key)) {
      case Pass(:final value):
        object = value;
      case Fail(:final issues):
        return Fail(issues);
    }
    final url = query.isEmpty ? object : object.replace(queryParameters: query);
    try {
      return _checked(method, await _exchange(method, url, (headers: headers, body: body)));
    } on Object catch (error) {
      return Fail(Issues.single(UpstreamFailed('s3', cause: error)));
    }
  }

  /// Signs the [request] and sends it to the [url] with the [method], and gives the response.
  ///
  /// This method can throw. The caller must catch the error.
  Future<S3Response> _exchange(String method, Uri url, ({Map<String, String> headers, List<int>? body}) request) async {
    final (:headers, :body) = request;
    final signed = signer.signHeaders(method: method, url: url, at: _clock(), headers: headers, body: body ?? const []);
    final sent = await _http.openUrl(method, url);
    for (final MapEntry(:key, :value) in {...headers, ...signed}.entries) {
      sent.headers.set(key, value, preserveHeaderCase: true);
    }
    if (body != null) {
      sent.contentLength = body.length;
      sent.add(body);
    }
    final response = await sent.close();
    final bytes = await response.fold(<int>[], (all, chunk) => all..addAll(chunk));
    final answer = <String, String>{};
    response.headers.forEach((name, values) => answer[name.toLowerCase()] = values.join(','));
    return S3Response(response.statusCode, answer, bytes);
  }

  /// Gives the [result] of the [method], or a `Fail` with `UpstreamFailed` for an error status.
  ///
  /// A `404` of a `GET`, a `HEAD` or a `DELETE` is a result: the object is not there.
  static Checked<S3Response> _checked(String method, S3Response result) {
    final absent = result.status == 404 && const {'GET', 'HEAD', 'DELETE'}.contains(method);
    if (result.status < 300 || absent) return Pass(result);
    return Fail(
      Issues.single(
        UpstreamFailed('s3', cause: String.fromCharCodes(result.bytes.take(500)), upstreamStatus: result.status),
      ),
    );
  }

  /// Gives the keys in the [bucket] that start with [prefix], in the order of their UTF-8 bytes.
  ///
  /// The result has a maximum of [limit] keys, and at most 1000. This method does not throw.
  ///
  /// If the call fails, gives a `Fail` with the issue of the service.
  Future<Checked<List<String>>> list(String bucket, {String prefix = '', int limit = 1000}) async {
    final answer = await send(
      bucket,
      '',
      method: 'GET',
      query: {'list-type': '2', 'prefix': prefix, 'max-keys': '${limit.clamp(0, 1000)}'},
    );
    return switch (answer) {
      Fail(:final issues) => Fail(issues),
      Pass(value: S3Response(status: 404)) => Fail(
        Issues.single(UpstreamFailed('s3', cause: 'no bucket $bucket', upstreamStatus: 404)),
      ),
      Pass(value: final response) => Pass([
        for (final match in _key.allMatches(utf8.decode(response.bytes))) _unescape(match.group(1)!),
      ]),
    };
  }

  /// A key in the XML answer of `ListObjectsV2`.
  static final _key = RegExp('<Key>([^<]*)</Key>');

  static String _unescape(String xml) => xml
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');

  /// Gives a presigned URL for the [method] on the object [key] in the [bucket], for [expires] from now.
  ///
  /// The client must send each of the [headers] with the same value. A [key] with a `.` or `..` segment gives a `Fail`
  /// with `InvalidFormat`. This method does not throw.
  Checked<Uri> presign(
    String bucket,
    String key, {
    required String method,
    required Duration expires,
    Map<String, String> headers = const {},
  }) => switch (objectUri(bucket, key)) {
    Pass(value: final url) => Pass(
      signer.presign(method: method, url: url, at: _clock(), expires: expires, headers: headers),
    ),
    Fail(:final issues) => Fail(issues),
  };

  /// Closes the connections of the client. Do not call [send] after this method.
  void close() => _http.close(force: true);
}
