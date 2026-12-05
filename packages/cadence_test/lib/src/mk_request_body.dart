part of 'mk_request.dart';

/// The steps of [MkRequest] that choose the version and encode the body.
extension _BodySteps on MkRequest {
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
}

/// Gives the [template] of a path with the value of each parameter `:name` of [values], encoded.
String _filledPath(Map<String, String> values, String template) => template.replaceAllMapped(
  RegExp(':([A-Za-z_][A-Za-z0-9_]*)'),
  (match) => Uri.encodeComponent(values[match[1]!] ?? ''),
);

/// Gives the [request] with each parameter of [query]. A list value gives one parameter for each item.
MkRequest _withQuery(Map<String, Object> query, MkRequest request) => [
  for (final MapEntry(:key, :value) in query.entries)
    for (final item in value is List ? value : [value]) (key, item as Object),
].fold(request, (request, parameter) => request.query(parameter.$1, parameter.$2));

/// Gives the [request] with each header of [headers].
MkRequest _withHeaders(Map<String, String> headers, MkRequest request) =>
    headers.entries.fold(request, (request, header) => request.header(header.key, header.value));

List<int> _multipart(Map<String, Object?> parts, String boundary) => [
  for (final MapEntry(:key, :value) in parts.entries)
    for (final item in value is List<Object?> ? value : [value])
      if (item != null) ..._part(boundary, key, item),
  ...utf8.encode('--$boundary--\r\n'),
];

/// Gives the bytes of the part [name] with the [value], after the [boundary].
///
/// A file has its name and its type. A string, a number or a bool is text. Another value is JSON.
List<int> _part(String boundary, String name, Object value) {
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
String _quote(String value) => value.replaceAll('"', '%22').replaceAll('\r', '%0D').replaceAll('\n', '%0A');
