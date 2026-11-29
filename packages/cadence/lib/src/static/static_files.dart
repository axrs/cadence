/// The routes that serve the static files of an app, for example the front end of a backend for a front end.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../handler/api_handler.dart';
import '../handler/request_context.dart';
import '../http/encoded_body.dart';
import '../http/entity_tag.dart';
import '../http/headers.dart';
import '../http/http_date.dart';
import '../reply/payload.dart';
import '../reply/reply.dart';
import '../route/route.dart';
import 'file_source.dart';

/// Gives the `Cache-Control` value of the file at [path], or `null` for no header.
typedef CacheRule = String? Function(String path);

/// Serves the files of a [FileSource] under a [prefix], with `GET` and `HEAD`.
///
/// Add the [routes] to the routes of the app:
///
/// ```dart
/// routes: [...apiRoutes, ...StaticFiles('/app', source: source, fallback: 'index.html').routes<Deps>()],
/// ```
///
/// The routes give these responses:
///
/// - `200` with the file, and the headers `ETag`, `Last-Modified`, `Cache-Control` and `Accept-Ranges`.
/// - `304` if `If-None-Match` or `If-Modified-Since` shows that the client has the file.
/// - `206` with `Content-Range` for one range of `Range`, or with `multipart/byteranges` for a list of ranges. If
///   `If-Range` does not match the file, the response is `200`. The engine gives the ranges, as for each
///   `RawPayload`, and the source reads only the bytes of each range.
/// - `416` with `Content-Range: bytes */<size>` if no range is in the file.
/// - `404` if there is no file, or if the path has a segment that starts with `.`, a `\`, a `/`, or a control
///   character. The routes do not ask the source for such a path.
///
/// The path `<prefix>` serves the [index] of the root. A path with no file serves `<path>/<index>`, if there is
/// one. If you give a [fallback], a path with no file and no `.` in its last segment serves the [fallback].
/// An example is the `index.html` of a single-page app.
///
/// Each route is hidden, so the OpenAPI document does not have it. A path has [maxDepth] segments at most after the
/// [prefix]. A longer path gives `404`.
final class StaticFiles {
  /// Makes the static files of the [source] under the [prefix], for example `/app` or `/`.
  ///
  /// The [cache] rule gives the `Cache-Control` of each file. The default is [cacheOf]. The [types] add content
  /// types to [contentTypes] or replace them, by extension, for example `{'wasm': 'application/wasm'}`. If you give
  /// a [csp], an HTML file gets these sources in its `Content-Security-Policy`, for example `"script-src 'self'"`.
  /// The [name] is the name of the first endpoint. Give a different name to each `StaticFiles` of the app.
  ///
  /// If you give [precompressed] codings, for example [brotliAndGzip], the routes send a compressed copy of a file
  /// to a client that accepts it.
  const StaticFiles(
    this.prefix, {
    required this.source,
    this.index = 'index.html',
    this.fallback,
    this.cache = cacheOf,
    this.types = const {},
    this.csp,
    this.maxDepth = 8,
    this.name = 'StaticFiles',
    this.precompressed = const {},
  });

  /// The start of each path, for example `/app`. Use `/` for the root.
  final String prefix;

  /// The files.
  final FileSource source;

  /// The file of a folder, or `null` for no index.
  final String? index;

  /// The file for a path with no file and no extension, or `null` for `404`.
  final String? fallback;

  /// The rule for the `Cache-Control` of each file.
  final CacheRule cache;

  /// The content types of the app, by extension in lower case. They replace the types of [contentTypes].
  final Map<String, String> types;

  /// The sources to add to the `Content-Security-Policy` of an HTML file, or `null`.
  final String? csp;

  /// The maximum number of segments of a path after the [prefix].
  final int maxDepth;

  /// The name of the first endpoint. The other endpoints have the name and their depth, for example
  /// `StaticFiles2`.
  final String name;

  /// The content codings of the compressed copies of each file, with the extension of the copy, in the order of
  /// the server. The default is no copies.
  ///
  /// For the file `app.js` and the coding `{'gzip': '.gz'}`, the copy is `app.js.gz` in the same [source]. If
  /// `Accept-Encoding` accepts a coding, and the source has its copy, the response has the bytes of the copy:
  ///
  /// - `Content-Encoding` is the coding, and `Content-Type` is the type of the file.
  /// - `ETag` is the tag of the copy with the coding, for example `"5a1f-3c-gzip"`. `Last-Modified` is the time of
  ///   the copy.
  /// - A range is a range of the bytes of the copy. A list of ranges gives the whole copy.
  ///
  /// The routes choose the coding with the highest quality in `Accept-Encoding`. For the same quality, they use the
  /// order of this map. If the quality of `identity` is higher, the response is the file. Each response of the
  /// routes gets `Vary: Accept-Encoding`. A copy stays a file of the source, so a client can also ask for `app.js.gz`.
  final Map<String, String> precompressed;

  /// The copies that a build tool makes: Brotli (`.br`) first, then gzip (`.gz`).
  static const brotliAndGzip = {'br': '.br', 'gzip': '.gz'};

  /// The `Cache-Control` value of a hashed asset: the client keeps it for one year.
  static const immutable = 'public, max-age=31536000, immutable';

  /// The default [CacheRule]:
  ///
  /// - An HTML file gets `no-cache`: the client asks again each time, with its `ETag`.
  /// - A file with a hash of 8 or more hexadecimal digits in its name, for example `app.3f9a1c2b.js`, gets
  ///   [immutable].
  /// - Each other file gets `public, max-age=3600`.
  static String? cacheOf(String path) {
    if (_extensionOf(path) case 'html' || 'htm') return 'no-cache';
    // `split` always gives one item or more, so the list is not empty.
    // ignore: avoid-unsafe-collection-methods
    if (_hashed.hasMatch(path.split('/').last)) return immutable;
    return 'public, max-age=3600';
  }

  /// The content types that the routes know, by extension. A file with another extension is
  /// `application/octet-stream`.
  static const contentTypes = {
    'html': 'text/html; charset=utf-8',
    'htm': 'text/html; charset=utf-8',
    'css': 'text/css; charset=utf-8',
    'js': 'text/javascript; charset=utf-8',
    'mjs': 'text/javascript; charset=utf-8',
    'json': 'application/json',
    'map': 'application/json',
    'webmanifest': 'application/manifest+json',
    'txt': 'text/plain; charset=utf-8',
    'csv': 'text/csv; charset=utf-8',
    'xml': 'application/xml',
    'svg': 'image/svg+xml',
    'png': 'image/png',
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'gif': 'image/gif',
    'webp': 'image/webp',
    'avif': 'image/avif',
    'ico': 'image/x-icon',
    'woff': 'font/woff',
    'woff2': 'font/woff2',
    'ttf': 'font/ttf',
    'otf': 'font/otf',
    'wasm': 'application/wasm',
    'pdf': 'application/pdf',
    'mp4': 'video/mp4',
    'webm': 'video/webm',
    'mp3': 'audio/mpeg',
  };

  /// Gives the content type of the file at [path], from its extension.
  String contentTypeOf(String path) {
    final extension = _extensionOf(path);
    return types[extension] ?? contentTypes[extension] ?? 'application/octet-stream';
  }

  /// Gives the routes: one `GET` route for each depth from 0 to [maxDepth]. Each route also serves `HEAD`.
  ///
  /// `App.build` checks the routes. A [prefix] that is not a correct path template gives a `Fail` there.
  List<Route<Object?, D>> routes<D>() => [
    for (var depth = 0; depth <= maxDepth; depth++)
      Route.of(_endpointAt(depth), (_) => _StaticHandler(this), hidden: true),
  ];

  /// Gives the endpoint for a path with [depth] segments after the prefix. Each segment is a parameter.
  Endpoint<Object?> _endpointAt(int depth) {
    final base = prefix == '/' ? '' : prefix;
    return Endpoint.get(
      depth == 0 ? (base.isEmpty ? '/' : base) : '$base/${[for (var i = 1; i <= depth; i++) ':p$i'].join('/')}',
      name: depth == 0 ? name : '$name$depth',
      incoming: RequestContract(name: 'Incoming$name$depth', read: _reader(depth)),
      responses: const {
        200: ResponseSpec.empty(),
        206: ResponseSpec.empty(),
        304: ResponseSpec.empty(),
        416: ResponseSpec.empty(),
      },
      issues: {NotFound.info},
      authentication: .none,
      description: 'Serves a static file.',
    );
  }

  static Checked<Object?> Function(RequestReader r) _reader(int depth) => (r) {
    final parts = [for (var i = 1; i <= depth; i++) r.path('p$i', const TextRule())];
    return r.build(() => [for (final part in parts) part.value]);
  };

  static final _hashed = RegExp(r'[.\-_][0-9a-fA-F]{8,}\.[A-Za-z0-9]+$');

  static String _extensionOf(String path) {
    // `split` always gives one item or more, so the list is not empty.
    // ignore: avoid-unsafe-collection-methods
    final last = path.split('/').last;
    final dot = last.lastIndexOf('.');
    return dot < 0 ? '' : last.substring(dot + 1).toLowerCase();
  }

  @override
  String toString() => 'StaticFiles($prefix, ${source.runtimeType})';
}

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
      final tag = EntityTag.parse(found.etag)?.withCoding(coding)?.toString() ?? found.etag;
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
      final current = EntityTag.parse(info.etag);
      final tags = EntityTag.parseList(match);
      return current != null && tags != null && tags.any(current.weakMatch);
    }
    final since = headers.first('if-modified-since');
    final date = since == null ? null : parseHttpDate(since);
    return date != null && !_seconds(info.modified).isAfter(date);
  }

  static DateTime _seconds(DateTime time) {
    final utc = time.toUtc();
    return DateTime.utc(utc.year, utc.month, utc.day, utc.hour, utc.minute, utc.second);
  }
}
