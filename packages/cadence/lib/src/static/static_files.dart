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

part 'static_handler.dart';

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
