/// The samples of the guide to static files.
library;

import 'package:cadence/cadence.dart';

// #docregion setup
/// The routes of the front end: the files of a single-page app under `/app`.
///
/// A path with no file and no extension, for example `/app/notes/nte_1`, gets `index.html`. The app then shows
/// the page of the path.
List<Route<Object?, D>> frontEndRoutes<D>(FileSource source) => StaticFiles(
  '/app',
  source: source,
  fallback: 'index.html',
  csp: "script-src 'self'; style-src 'self'; connect-src 'self'",
).routes<D>();
// #enddocregion setup

// #docregion cache
/// The cache rule of the front end: the default rule, and `no-store` for the configuration of the app.
String? frontEndCache(String path) => path == 'config.json' ? 'no-store' : StaticFiles.cacheOf(path);

/// The static files with the cache rule and one more content type.
StaticFiles frontEnd(FileSource source) => StaticFiles(
  '/app',
  source: source,
  cache: frontEndCache,
  types: const {'glb': 'model/gltf-binary'},
);
// #enddocregion cache

// #docregion source
/// A source that keeps the build of the front end in memory, for a test or for a few small files.
final source = InMemoryFileSource.text({
  'index.html': '<!doctype html><script src="app.3f9a1c2b.js"></script>',
  'app.3f9a1c2b.js': 'console.log("notes");',
  'config.json': '{"api": "/notes"}',
});
// #enddocregion source

// #docregion precompressed
/// The static files with the `.br` and `.gz` copies that the build of the front end makes, for example
/// `app.3f9a1c2b.js.br` next to `app.3f9a1c2b.js`.
List<Route<Object?, D>> compressedRoutes<D>(FileSource source) =>
    StaticFiles('/app', source: source, fallback: 'index.html', precompressed: StaticFiles.brotliAndGzip).routes<D>();
// #enddocregion precompressed
