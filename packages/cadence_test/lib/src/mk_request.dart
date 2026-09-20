/// The builder of the requests that a test sends.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// A request for a test. Each builder method gives a new request, so a test can share a base request.
///
/// ```dart
/// final request = MkRequest.get('/products/prd_1').accept('application/json').bearer('token');
/// final raw = request.toRaw().valueOrNull!;
/// ```
///
/// The body is Data or raw bytes. [toRaw] encodes the Data with the codec of the `Content-Type`, or with the
/// fallback codec if the request has no `Content-Type`.
final class MkRequest {
  /// Makes a request with the [method] and the [path]. The [path] can have a query, for example `/products?page=2`.
  ///
  /// If [data] is not `null`, the request has a body with this Data.
  MkRequest(HttpMethod method, String path, {Object? data})
    : this._(method: method, uri: Uri.parse(path), headers: const Headers.empty(), data: data);

  /// Makes a `GET` request for the [path].
  factory MkRequest.get(String path) => MkRequest(HttpMethod.get, path);

  /// Makes a `POST` request for the [path], with a body of [data] if it is not `null`.
  factory MkRequest.post(String path, {Object? data}) => MkRequest(HttpMethod.post, path, data: data);

  const MkRequest._({
    required this.method,
    required this.uri,
    required this.headers,
    this.data,
    this.bytes,
    this.principal,
  });

  /// Makes the request of [endpoint] for the value [incoming], with the `toRequest` function of its contract.
  ///
  /// The path parameters go into the template of the endpoint. If the contract has no `toRequest` function, the
  /// result is a `Fail` with `Required` at `/toRequest`.
  static Checked<MkRequest> of<I>(Endpoint<I> endpoint, I incoming) {
    final toRequest = endpoint.incoming.toRequest;
    if (toRequest == null) {
      return Fail(
        Issues.single(
          const Required(),
          at: IssuePath.root / 'toRequest',
          hint: Because('The contract ${endpoint.incoming.name} has no toRequest function.'),
        ),
      );
    }
    final parts = toRequest(incoming);
    final path = endpoint.path.replaceAllMapped(
      RegExp(':([A-Za-z_][A-Za-z0-9_]*)'),
      (match) => Uri.encodeComponent(parts.path[match[1]!] ?? ''),
    );
    var request = MkRequest(endpoint.method, path, data: parts.body);
    for (final MapEntry(:key, :value) in parts.query.entries) {
      for (final item in value is List ? value : [value]) {
        request = request.query(key, item as Object);
      }
    }
    for (final MapEntry(:key, :value) in parts.headers.entries) {
      request = request.header(key, value);
    }
    return Pass(request);
  }

  /// The method.
  final HttpMethod method;

  /// The path and the query.
  final Uri uri;

  /// The headers.
  final Headers headers;

  /// The Data of the body, or `null`.
  final Object? data;

  /// The raw bytes of the body, or `null`. The bytes replace the [data].
  final List<int>? bytes;

  /// The claims that a system before the app verified, or `null`.
  final Principal? principal;

  /// Gives this request with the header [name] added. A header with the same name stays.
  MkRequest header(String name, Object value) => _with(headers: headers.add(name, value));

  /// Gives this request with the query parameter [name] added. A parameter with the same name stays.
  MkRequest query(String name, Object value) {
    final all = {
      for (final MapEntry(:key, :value) in uri.queryParametersAll.entries) key: [...value],
    };
    (all[name] ??= []).add('$value');
    return _with(uri: uri.replace(queryParameters: all));
  }

  /// Gives this request with the header `Accept` set to [mediaType].
  MkRequest accept(String mediaType) => _with(headers: headers.set('accept', mediaType));

  /// Gives this request with the header `Content-Type` set to [mediaType]. The codec of this type encodes the Data.
  MkRequest contentType(String mediaType) => _with(headers: headers.set('content-type', mediaType));

  /// Gives this request with the header `Authorization` set to `Bearer` and the [token].
  MkRequest bearer(String token) => _with(headers: headers.set('authorization', 'Bearer $token'));

  /// Gives this request with the header `Idempotency-Key` set to [key]. If [key] is `null`, the header is removed.
  MkRequest idempotencyKey(String? key) => _set('idempotency-key', key);

  /// Gives this request with the header `If-Match` set to [etag]. If [etag] is `null`, the header is removed.
  MkRequest ifMatch(String? etag) => _set('if-match', etag);

  /// Gives this request with the [claims] of an identity that a system before the app verified.
  ///
  /// The claim `sub` is the subject. An authenticator for a gateway reads these claims.
  MkRequest claims(Map<String, Object?> claims) => _with(
    principal: Principal(subject: claims['sub'] as String?, claims: claims),
  );

  /// Gives this request with the body [bytes], with no encoding. Use it for a body that is not valid.
  MkRequest raw(List<int> bytes) => _with(bytes: bytes);

  /// Changes this request into the [RawRequest] that an adapter gives to the app.
  ///
  /// The [codecs] encode the Data. The default is JSON only. If the request has no `Content-Type`, the encoded body
  /// gives it. If no codec encodes the Data, the result is a `Fail`.
  Checked<RawRequest> toRaw({CodecRegistry? codecs, String requestId = 'req_test'}) {
    final registry = codecs ?? CodecRegistry(const [JsonCodec()], fallback: const JsonCodec());
    var headers = this.headers;
    RequestBody body;
    if (bytes case final bytes?) {
      body = RequestBody.bytes(bytes);
    } else if (data case final data?) {
      final Codec codec;
      switch (headers.first('content-type')) {
        case null:
          codec = registry.fallback;
        case final type:
          switch (registry.forContentType(type)) {
            case Fail(:final issues):
              return Fail(issues);
            case Pass(:final value):
              codec = value;
          }
      }
      switch (codec.encode(data)) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(value: final encoded):
          body = RequestBody.bytes(encoded.bytes ?? const []);
          if (!headers.contains('content-type') && encoded.contentType != null) {
            headers = headers.add('content-type', encoded.contentType!);
          }
      }
    } else {
      body = RequestBody.empty();
    }
    return Pass(
      RawRequest(
        method: method,
        uri: uri,
        headers: headers,
        body: body,
        principal: principal,
        meta: RequestMeta(requestId: requestId, source: 'mk'),
      ),
    );
  }

  MkRequest _set(String name, String? value) =>
      _with(headers: value == null ? headers.reset(name) : headers.set(name, value));

  MkRequest _with({Uri? uri, Headers? headers, List<int>? bytes, Principal? principal}) => MkRequest._(
    method: method,
    uri: uri ?? this.uri,
    headers: headers ?? this.headers,
    data: data,
    bytes: bytes ?? this.bytes,
    principal: principal ?? this.principal,
  );

  @override
  String toString() => 'MkRequest(${method.value} $uri)';
}
