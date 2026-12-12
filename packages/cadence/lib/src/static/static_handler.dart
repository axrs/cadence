part of 'static_files.dart';

/// A segment that the routes serve: not empty, no `.` at the start, no separator and no control character.
bool _safe(String segment) =>
    segment.isNotEmpty &&
    !segment.startsWith('.') &&
    !segment.codeUnits.any((unit) => unit < 0x20 || unit == 0x7f) &&
    !segment.contains('/') &&
    !segment.contains(r'\');

/// The path, the facts and the content coding of the bytes of a file. A `null` coding is the file itself.
typedef _Variant = (String, FileInfo, String?);

final class _StaticHandler extends ActionHandler<Object?> {
  const _StaticHandler(this.files);

  final StaticFiles files;

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async {
    final segments = (incoming! as List<Object?>).cast<String>();
    final missing = Reply.fail(NotFound('file', id: segments.join('/')));
    if (!segments.every(_safe)) return missing;
    for (final candidate in _candidatesOf(segments)) {
      if (await _found(candidate, ctx) case final reply?) return reply;
    }
    return missing;
  }

  /// Gives the paths to try for the [segments]: the file, the index of the folder, and the fallback page.
  List<String> _candidatesOf(List<String> segments) {
    final path = segments.join('/');
    final (index, fallback) = (files.index, files.fallback);
    return [
      if (segments.isNotEmpty) path,
      if (index != null) segments.isEmpty ? index : '$path/$index',
      if (fallback != null && segments.lastOrNull?.contains('.') == false) fallback,
    ];
  }

  /// Gives the reply for the file at [candidate], or `null` if the source has no file there.
  Future<Reply?> _found(String candidate, RequestContext ctx) async {
    switch (await files.source.stat(candidate)) {
      case Fail(:final issues):
        return Reply.reject(issues);
      case Pass(value: final info?):
        return switch (await _variant(candidate, info, ctx.headers)) {
          Fail(:final issues) => Reply.reject(issues),
          Pass(:final value) => _serve(candidate, value, ctx),
        };
      case Pass(value: null):
        return null;
    }
  }

  /// Gives the path, the facts and the coding of the copy of the file at [path] that `Accept-Encoding` in [headers]
  /// prefers. If the client accepts no copy, or the source has no copy, gives the file with a `null` coding.
  Future<Checked<_Variant>> _variant(String path, FileInfo info, Headers headers) async {
    final plain = Pass<_Variant>((path, info, null));
    final copies = files.precompressed;
    if (copies.isEmpty || copies.values.any(path.endsWith)) return plain;
    for (final coding in _codingsOf(headers)) {
      switch (await _copyOf(path, coding)) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(value: final copy?):
          return Pass(copy);
        case Pass(value: null):
          break;
      }
    }
    return plain;
  }

  /// Gives the codings of the copies that `Accept-Encoding` in [headers] accepts, the preferred coding first.
  ///
  /// A coding must have a quality more than 0, and not less than `identity`. For the same quality, keep the order
  /// of the map.
  List<String> _codingsOf(Headers headers) {
    final qualities = _qualities(headers.values('accept-encoding').join(','));
    double quality(String coding) => qualities[coding] ?? qualities['*'] ?? 0;
    final identity = qualities['identity'] ?? qualities['*'] ?? 1;
    final codings = [
      for (final coding in files.precompressed.keys)
        if (quality(coding) > 0 && quality(coding) >= identity) coding,
    ];
    return [...codings]..sort((a, b) {
      final byQuality = quality(b).compareTo(quality(a));
      return byQuality != 0 ? byQuality : codings.indexOf(a).compareTo(codings.indexOf(b));
    });
  }

  /// Gives the copy of the file at [path] with the content [coding], or `null` if the source has no copy.
  Future<Checked<_Variant?>> _copyOf(String path, String coding) async {
    final copy = '$path${files.precompressed[coding] ?? ''}';
    return (await files.source.stat(copy)).map((found) {
      if (found == null) return null;
      final tag = EntityTag.tryParse(found.etag)?.withCoding(coding)?.toString() ?? found.etag;
      return (copy, FileInfo(size: found.size, modified: found.modified, etag: tag), coding);
    });
  }

  /// Gives the quality of each coding of the `Accept-Encoding` [header], in lower case. `x-gzip` is `gzip`.
  static Map<String, double> _qualities(String header) {
    final qualities = <String, double>{};
    for (final part in header.split(',')) {
      final pieces = part.split(';');
      // `split` always gives one item or more, so the list is not empty.
      // ignore: avoid-unsafe-collection-methods
      var name = pieces.first.trim().toLowerCase();
      if (name.isEmpty) continue;
      if (name == 'x-gzip') name = 'gzip';
      var q = 1.0;
      for (final parameter in pieces.skip(1)) {
        final [key, ...value] = parameter.split('=');
        if (key.trim().toLowerCase() == 'q') q = (double.tryParse(value.join('=').trim()) ?? 1).clamp(0, 1).toDouble();
      }
      qualities[name] = q;
    }
    return qualities;
  }

  /// Gives the file at [path] with the bytes of the [variant]: the file, or its copy with a content coding.
  Future<Reply> _serve(String path, _Variant variant, RequestContext ctx) async {
    final (read, info, coding) = variant;
    final type = files.contentTypeOf(path);
    final headers = _headersOf(path, info, type: type);
    if (_notModified(ctx.headers, info)) return Reply.status(304, Payload.empty, headers: headers);
    // The engine answers `Range` and `If-Range`. It reads only the bytes of the range from the source.
    return switch (await files.source.read(read)) {
      Fail(:final issues) => Reply.reject(issues),
      Pass(value: final stream) => Reply.status(
        200,
        RawPayload(
          EncodedBody.stream(stream, contentType: type, contentEncoding: coding, length: info.size),
          readRange: (range) => files.source.read(read, range: range),
        ),
        headers: headers,
      ),
    };
  }

  /// Gives the headers of the file at [path]: the tag, the date, `Vary`, the cache and the policy of an HTML page.
  Headers _headersOf(String path, FileInfo info, {required String type}) {
    var headers = const Headers.empty().set('etag', info.etag).set('last-modified', formatHttpDate(info.modified));
    if (files.precompressed.isNotEmpty) headers = headers.add('vary', 'Accept-Encoding');
    if (files.cache(path) case final value?) headers = headers.set('cache-control', value);
    if (files.csp case final csp? when type.startsWith('text/html')) {
      headers = headers.set('content-security-policy', csp);
    }
    return headers;
  }

  /// Whether the client has the file: `If-None-Match` matches its tag, or the file did not change after the date
  /// of `If-Modified-Since`. If the request has `If-None-Match`, the routes ignore `If-Modified-Since`.
  static bool _notModified(Headers headers, FileInfo info) {
    final match = headers.values('if-none-match').join(', ').trim();
    if (match.isNotEmpty) {
      if (match == '*') return true;
      final current = EntityTag.tryParse(info.etag);
      final tags = EntityTag.tryParseList(match);
      return current != null && tags != null && tags.any(current.weakMatch);
    }
    final since = headers.first('if-modified-since');
    final date = since == null ? null : tryParseHttpDate(since);
    return date != null && !_seconds(info.modified).isAfter(date);
  }

  static DateTime _seconds(DateTime time) {
    final utc = time.toUtc();
    return DateTime.utc(utc.year, utc.month, utc.day, utc.hour, utc.minute, utc.second);
  }
}
