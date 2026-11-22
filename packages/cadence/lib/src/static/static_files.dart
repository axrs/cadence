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
/// - `206` with `Content-Range` for one range of `Range`. If `If-Range` does not match the file, the response is
///   `200`. A `Range` with more than one range gives `200` with the whole file.
/// - `416` with `Content-Range: bytes */<size>` if the range is not in the file.
/// - `404` if there is no file, or if the path has a segment that starts with `.`, a `\`, a `/`, or a control
///   character. The routes do not ask the source for such a path.
///
/// The path `<prefix>` serves the [index] of the root. A path with no file serves `<path>/<index>`, if there is
/// one. If you give a [fallback], a path with no file and no `.` in its last segment serves the [fallback], for
/// example the `index.html` of a single-page app.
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
  List<Route<Object?, D>> routes<D>() {
    final base = prefix == '/' ? '' : prefix;
    return [
      for (var depth = 0; depth <= maxDepth; depth++)
        Route.of(
          Endpoint.get(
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
          ),
          (_) => _StaticHandler(this),
          hidden: true,
        ),
    ];
  }

  static Checked<Object?> Function(RequestReader r) _reader(int depth) => (r) {
    final parts = [for (var i = 1; i <= depth; i++) r.path('p$i', const TextRule())];
    return r.build(() => [for (final part in parts) part.value]);
  };

  static final _hashed = RegExp(r'[.\-_][0-9a-fA-F]{8,}\.[A-Za-z0-9]+$');

  static String _extensionOf(String path) {
    final last = path.split('/').last;
    final dot = last.lastIndexOf('.');
    return dot < 0 ? '' : last.substring(dot + 1).toLowerCase();
  }

  @override
  String toString() => 'StaticFiles($prefix, $source)';
}

/// A segment that the routes serve: not empty, no `.` at the start, no separator and no control character.
bool _safe(String segment) =>
    segment.isNotEmpty &&
    !segment.startsWith('.') &&
    !segment.codeUnits.any((unit) => unit < 0x20 || unit == 0x7f) &&
    !segment.contains('/') &&
    !segment.contains(r'\');

/// The range of a request: no range, one range, or a range that is not in the file.
sealed class _Range {
  const _Range();
}

final class _Whole extends _Range {
  const _Whole();
}

final class _Part extends _Range {
  const _Part(this.range);
  final ByteRange range;
}

final class _Unsatisfiable extends _Range {
  const _Unsatisfiable();
}

final class _StaticHandler extends ActionHandler<Object?> {
  const _StaticHandler(this.files);

  final StaticFiles files;

  static final _bytes = RegExp(r'^bytes=(\d*)-(\d*)$');

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async {
    final segments = incoming! as List<String>;
    final missing = Reply.fail(NotFound('file', segments.join('/')));
    if (!segments.every(_safe)) return missing;
    final path = segments.join('/');
    final index = files.index;
    final fallback = files.fallback;
    final candidates = [
      if (segments.isNotEmpty) path,
      if (index != null) segments.isEmpty ? index : '$path/$index',
      if (fallback != null && segments.isNotEmpty && !segments.last.contains('.')) fallback,
    ];
    for (final candidate in candidates) {
      switch (await files.source.stat(candidate)) {
        case Fail(:final issues):
          return Reply.reject(issues);
        case Pass(value: final info?):
          return _serve(candidate, info, ctx);
        case Pass(value: null):
          continue;
      }
    }
    return missing;
  }

  Future<Reply> _serve(String path, FileInfo info, RequestContext ctx) async {
    final type = files.contentTypeOf(path);
    var headers = const Headers.empty()
        .set('etag', info.etag)
        .set('last-modified', formatHttpDate(info.modified))
        .set('accept-ranges', 'bytes');
    if (files.cache(path) case final value?) headers = headers.set('cache-control', value);
    if (files.csp case final csp? when type.startsWith('text/html')) {
      headers = headers.set('content-security-policy', csp);
    }
    if (_notModified(ctx.headers, info)) return Reply.status(304, Payload.empty, headers: headers);
    final range = _rangeOf(ctx.headers, info);
    if (range is _Unsatisfiable) {
      return Reply.status(416, Payload.empty, headers: headers.set('content-range', 'bytes */${info.size}'));
    }
    final part = range is _Part ? range.range : null;
    return switch (await files.source.read(path, range: part)) {
      Fail(:final issues) => Reply.reject(issues),
      Pass(value: final stream) when part != null => Reply.status(
        206,
        RawPayload(EncodedBody.stream(stream, contentType: type, length: part.length)),
        headers: headers.set('content-range', 'bytes ${part.start}-${part.end}/${info.size}'),
      ),
      Pass(value: final stream) => Reply.status(
        200,
        RawPayload(EncodedBody.stream(stream, contentType: type, length: info.size)),
        headers: headers,
      ),
    };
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

  /// Gives the range of the `Range` header. A header that is not correct, or a list of ranges, gives the whole file.
  static _Range _rangeOf(Headers headers, FileInfo info) {
    final text = headers.first('range')?.trim();
    if (text == null || !_ifRangeMatches(headers.first('if-range'), info)) return const _Whole();
    final match = _bytes.firstMatch(text);
    if (match == null) return const _Whole();
    final (first, last) = (match[1]!, match[2]!);
    final size = info.size;
    if (first.isEmpty) {
      final suffix = int.tryParse(last);
      if (suffix == null) return const _Whole();
      if (suffix == 0 || size == 0) return const _Unsatisfiable();
      return _Part(ByteRange(suffix >= size ? 0 : size - suffix, size - 1));
    }
    final start = int.tryParse(first);
    final end = last.isEmpty ? size - 1 : int.tryParse(last);
    if (start == null || end == null) return const _Whole();
    if (start >= size) return const _Unsatisfiable();
    if (end < start) return const _Whole();
    return _Part(ByteRange(start, end >= size ? size - 1 : end));
  }

  /// Whether the `If-Range` [value] lets the range apply: it is `null`, the same strong tag, or the same date.
  static bool _ifRangeMatches(String? value, FileInfo info) {
    if (value == null) return true;
    final text = value.trim();
    if (text.startsWith('"') || text.startsWith('W/')) {
      final (current, given) = (EntityTag.parse(info.etag), EntityTag.parse(text));
      return current != null && given != null && current.strongMatch(given);
    }
    final date = parseHttpDate(text);
    return date != null && date == _seconds(info.modified);
  }

  static DateTime _seconds(DateTime time) {
    final utc = time.toUtc();
    return DateTime.utc(utc.year, utc.month, utc.day, utc.hour, utc.minute, utc.second);
  }
}
