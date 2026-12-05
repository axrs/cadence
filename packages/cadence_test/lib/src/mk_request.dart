/// The builder of the requests that a test sends.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'mk_file.dart';
import 'sample_request.dart';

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

  /// Makes a request with a `multipart/form-data` body of the [parts] (RFC 7578).
  ///
  /// Each entry of [parts] is a name and a value:
  ///
  /// - An [MkFile] is a file part, with its filename and its type.
  /// - A text, a number or a `bool` is a text part.
  /// - A list gives one part for each item, with the same name.
  /// - Another value is a part with its JSON text and the type `application/json`. `MultipartCodec` merges the
  ///   fields of a part with the name `json`.
  /// - A `null` value gives no part.
  ///
  /// The app must have `MultipartCodec` in its codecs.
  factory MkRequest.multipart(
    HttpMethod method,
    String path,
    Map<String, Object?> parts, {
    String boundary = 'cadence-mk-boundary',
  }) => MkRequest._(
    method: method,
    uri: Uri.parse(path),
    headers: const Headers.empty().set('content-type', 'multipart/form-data; boundary=$boundary'),
    bytes: _multipart(parts, boundary),
  );

  const MkRequest._({
    required this.method,
    required this.uri,
    required this.headers,
    this.data,
    this.bytes,
    this.principal,
    this.pendingVersion,
    this.clientIp = defaultClientIp,
  });

  /// The client address of each request, unless [from] changes it. It is an address for documents (RFC 5737).
  static const defaultClientIp = '192.0.2.1';

  /// Gives a request that the incoming contract of [endpoint] accepts, from the rules of the contract.
  ///
  /// The same [seed] gives the same request. If the sampler does not know a rule, the result is a `Fail` with
  /// `NoSample`. See `sampleRequest`. This method does not throw.
  static Checked<MkRequest> sample(Endpoint<Object?> endpoint, {int seed = 0}) => sampleRequest(endpoint, seed: seed);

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
    final request = MkRequest(endpoint.method, _filledPath(parts.path, endpoint.path), data: parts.body);
    return Pass(_withHeaders(parts.headers, _withQuery(parts.query, request)));
  }

  /// Gives the [template] of a path with the value of each parameter `:name` of [values], encoded.
  static String _filledPath(Map<String, String> values, String template) => template.replaceAllMapped(
    RegExp(':([A-Za-z_][A-Za-z0-9_]*)'),
    (match) => Uri.encodeComponent(values[match[1]!] ?? ''),
  );

  /// Gives the [request] with each parameter of [query]. A list value gives one parameter for each item.
  static MkRequest _withQuery(Map<String, Object> query, MkRequest request) => [
    for (final MapEntry(:key, :value) in query.entries)
      for (final item in value is List ? value : [value]) (key, item as Object),
  ].fold(request, (request, parameter) => request.query(parameter.$1, parameter.$2));

  /// Gives the [request] with each header of [headers].
  static MkRequest _withHeaders(Map<String, String> headers, MkRequest request) =>
      headers.entries.fold(request, (request, header) => request.header(header.key, header.value));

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

  /// The version that [toRaw] adds with the first source of the app, or `null`.
  ///
  /// `version` sets this value when it gets no source.
  final ApiVersion? pendingVersion;

  /// The address of the client, which the adapter puts in `RequestMeta.clientIp`, or `null` for no address.
  final String? clientIp;

  /// Gives this request from the client address [ip]. Give `null` for a request with no address.
  MkRequest from(String? ip) => ._(
    method: method,
    uri: uri,
    headers: headers,
    data: data,
    bytes: bytes,
    principal: principal,
    pendingVersion: pendingVersion,
    clientIp: ip,
  );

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

  /// Gives this request with one more `Cookie` header with the cookie [name] and its [value].
  MkRequest cookie(String name, String value) => _with(headers: headers.add('cookie', '$name=$value'));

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

  /// Gives this request with the API [version], in the place that the source [via] reads.
  ///
  /// These are the places for each source:
  ///
  /// - `VersionSource.path`: a prefix of the path, for example `/v2/products/prd_1`.
  /// - `VersionSource.header`: the header.
  /// - `VersionSource.query`: the query parameter.
  /// - `VersionSource.mediaTypeParam`: a parameter of the header `Accept`, for example `application/json; v=2`.
  /// - `VersionSource.vendorMediaType`: the header `Accept`, for example `application/vnd.shop.v2+json`.
  ///
  /// If [via] is `null`, [toRaw] uses the first source of the `VersionPolicy` of the app.
  MkRequest version(ApiVersion version, {VersionSource? via}) {
    final base = _pending(null);
    return switch (via) {
      null => base._pending(version),
      PathVersion(:final pattern) => base._with(
        uri: uri.replace(path: '${pattern.replaceAll('{version}', '$version')}${uri.path}'),
      ),
      HeaderVersion(:final name) => base._with(headers: headers.set(name, '$version')),
      QueryVersion(:final name) => base.query(name, '$version'),
      MediaTypeParamVersion(:final param) => base._with(
        headers: headers.set('accept', '${headers.first('accept') ?? 'application/json'}; $param=$version'),
      ),
      VendorMediaTypeVersion(:final vendor) => base._with(
        headers: headers.set('accept', 'application/vnd.$vendor.v$version+json'),
      ),
    };
  }

  /// Changes this request into the [RawRequest] that an adapter gives to the app.
  ///
  /// The [codecs] encode the Data. The default is JSON only. If the request has no `Content-Type`, the encoded body
  /// gives it. If no codec encodes the Data, the result is a `Fail`.
  ///
  /// If the request has a [pendingVersion], the first source of [versions] adds it. If [versions] has no source,
  /// the result is a `Fail` with `Required` at `/versions/sources`.
  Checked<RawRequest> toRaw({CodecRegistry? codecs, VersionPolicy? versions, String requestId = 'req_test'}) {
    if (pendingVersion case final version?) {
      return _versioned(version, versions).andThen((request) => request.toRaw(codecs: codecs, requestId: requestId));
    }
    return _bodyOf(codecs).map(
      (encoded) => RawRequest(
        method: method,
        uri: uri,
        headers: encoded.headers,
        body: encoded.body,
        principal: principal,
        meta: RequestMeta(requestId: RequestId(requestId), source: 'mk', clientIp: clientIp),
      ),
    );
  }

  /// Gives the request with the [version] in the first source of the [versions] of the app.
  Checked<MkRequest> _versioned(ApiVersion version, VersionPolicy? versions) {
    final source = versions?.sources.firstOrNull;
    if (source != null) return Pass(this.version(version, via: source));
    return Fail(
      Issues.single(
        const Required(),
        at: IssuePath.root / 'versions' / 'sources',
        hint: Because('$this has the version $version, and the app has no version source.'),
      ),
    );
  }

  /// Gives the body of the request, and the headers with the content type of an encoded [data].
  Checked<({RequestBody body, Headers headers})> _bodyOf(CodecRegistry? codecs) {
    if (bytes case final bytes?) return Pass((body: RequestBody.bytes(bytes), headers: headers));
    final data = this.data;
    if (data == null) return Pass((body: RequestBody.empty(), headers: headers));
    final registry = codecs ?? CodecRegistry(const [JsonCodec()], fallback: const JsonCodec());
    return _codecOf(registry)
        .andThen((codec) => codec.encode(data))
        .map(
          (encoded) => (
            body: RequestBody.bytes(encoded.bytes ?? const []),
            headers: headers.contains('content-type') || encoded.contentType == null
                ? headers
                : headers.add('content-type', encoded.contentType!),
          ),
        );
  }

  /// Gives the codec of the content type of the request, or the fallback of the [registry].
  Checked<Codec> _codecOf(CodecRegistry registry) => switch (headers.first('content-type')) {
    null => Pass(registry.fallback),
    final type => registry.forContentType(type),
  };

  static List<int> _multipart(Map<String, Object?> parts, String boundary) => [
    for (final MapEntry(:key, :value) in parts.entries)
      for (final item in value is List<Object?> ? value : [value])
        if (item != null) ..._part(boundary, key, item),
    ...utf8.encode('--$boundary--\r\n'),
  ];

  /// Gives the bytes of the part [name] with the [value], after the [boundary].
  ///
  /// A file has its name and its type. A string, a number or a bool is text. Another value is JSON.
  static List<int> _part(String boundary, String name, Object value) {
    final disposition = 'Content-Disposition: form-data; name="${_quote(name)}"';
    final (headers, content) = switch (value) {
      MkFile(:final filename, :final type, :final bytes) => (
        '$disposition; filename="${_quote(filename)}"\r\nContent-Type: $type',
        bytes,
      ),
      String() || num() || bool() => (disposition, utf8.encode('$value')),
      _ => ('$disposition\r\nContent-Type: application/json', utf8.encode(jsonEncode(value))),
    };
    return [...utf8.encode('--$boundary\r\n$headers\r\n\r\n'), ...content, 0x0d, 0x0a];
  }

  /// Escapes the quotes and the backslashes of a parameter of `Content-Disposition`.
  // Write a quote, CR and LF as `%22`, `%0D` and `%0A`, as a browser does (WHATWG). A backslash stays as it is.
  static String _quote(String value) => value.replaceAll('"', '%22').replaceAll('\r', '%0D').replaceAll('\n', '%0A');

  MkRequest _set(String name, String? value) =>
      _with(headers: value == null ? headers.reset(name) : headers.set(name, value));

  MkRequest _with({Uri? uri, Headers? headers, List<int>? bytes, Principal? principal}) => ._(
    method: method,
    uri: uri ?? this.uri,
    headers: headers ?? this.headers,
    data: data,
    bytes: bytes ?? this.bytes,
    principal: principal ?? this.principal,
    pendingVersion: pendingVersion,
    clientIp: clientIp,
  );

  /// Gives the request with the [version], which [toRaw] puts in the first source of the app.
  ///
  /// If [version] is `null`, the request has no version that waits for [toRaw].
  MkRequest _pending(ApiVersion? version) => ._(
    method: method,
    uri: uri,
    headers: headers,
    data: data,
    bytes: bytes,
    principal: principal,
    pendingVersion: version,
    clientIp: clientIp,
  );

  @override
  String toString() => 'MkRequest(${method.value} $uri)';
}
