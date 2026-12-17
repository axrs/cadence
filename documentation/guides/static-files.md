# Static files

Serve the files of a front end, for example a single-page app, from the same app as its API: with validators,
`304`, ranges, compressed copies and a cache rule for each file.

## When to use it

| You want | Use |
|---|---|
| The files of a front end next to the API of a backend for a front end | `StaticFiles(prefix, source:)` and its `routes()` |
| The `index.html` of a single-page app for each page of the app | `fallback: 'index.html'` |
| The files of a folder of the disk, also on Lambda | `DirectorySource(root)` of `cadence_io` |
| Many files, large files, or files of many apps | A CDN in front of the app, or a bucket of the cloud |

An API for mobile apps and servers does not need static files. A large file goes through a storage
URL: see [uploads](uploads.md). `StaticFiles` is for the few files of a front end that a backend for a front end serves.

## Setup

Add the routes of `StaticFiles` to the routes of the app. Each route is a hidden `GET` route that also serves
`HEAD`, so the OpenAPI document does not show it:

<!-- sample: ../samples/lib/guides/static_files.dart#setup -->
```dart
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
```

The source gives the files. cadence has no `dart:io`, so it gives `FileSource`, an interface with two methods:

| Method | Gives |
|---|---|
| `stat(path)` | `Pass(FileInfo)` with the size, the time of the last change and a strong `ETag`, or `Pass(null)` if there is no file |
| `read(path, range:)` | `Pass` with the bytes as a stream, all of them or only the range |

`InMemoryFileSource` keeps the files in memory. Its tag is a hash of the bytes:

<!-- sample: ../samples/lib/guides/static_files.dart#source -->
```dart
/// A source that keeps the build of the front end in memory, for a test or for a few small files.
final source = InMemoryFileSource.text({
  'index.html': '<!doctype html><script src="app.3f9a1c2b.js"></script>',
  'app.3f9a1c2b.js': 'console.log("notes");',
  'config.json': '{"api": "/notes"}',
});
```

## Files of a folder

`DirectorySource(root)` of `cadence_io` reads the files of a folder of the disk. `cadence_shelf`, `cadence_relic`
and `cadence_server` export it again:

<!-- sample: ../samples/lib/guides/static_files_io.dart#folder -->
```dart
/// The routes of the front end, from the [folder] of the build, for example `build/web`.
List<Route<Object?, D>> folderRoutes<D>(String folder) => frontEndRoutes<D>(DirectorySource(folder));
```

| Rule | Effect |
|---|---|
| The real path of each file must be in the real path of the root | A link to a file outside the root gives `404`, also with `followLinks: true` |
| `followLinks: false`, the default | A path with a link in it gives `404`, also a link to a file in the root |
| A name with `:` | `404`. Windows uses `:` for a drive and for a stream of a file |
| The `ETag` | The size and the time of the last change, for example `"2a-5f1c3e0b8d2a0"`. The source does not read the bytes |
| An error of the file system | `Unexpected`, so `500`. A root that is not there gives `500` until it is there |

The source reads each file as a stream, and reads only the bytes of a range. It keeps no file in memory.

### On Lambda

A Lambda function serves the files of its deployment package. The package is read-only, and Lambda gives its
folder in `LAMBDA_TASK_ROOT`. Put the files in the package, for example in `public`, and add `cadence_io` to the
dependencies of the function:

<!-- sample: ../samples/lib/guides/static_files_io.dart#lambda -->
```dart
/// The routes of the front end on Lambda, from the folder `public` of the deployment package.
///
/// Lambda gives the folder of the package in `LAMBDA_TASK_ROOT`. The folder is read-only.
List<Route<Object?, D>> lambdaRoutes<D>([Map<String, String>? environment]) {
  final task = (environment ?? Platform.environment)['LAMBDA_TASK_ROOT'] ?? Directory.current.path;
  return frontEndRoutes<D>(DirectorySource('$task/public'));
}
```

A buffered integration sends 6 MB at most in one response, so keep the files small or use a CDN. API Gateway REST
APIs decode the path before the function. Then `%2F..` becomes a dot segment, and the URI of the request removes
it: the path stays under the prefix.

## Paths

| Request | The file |
|---|---|
| `/app` | `index.html` |
| `/app/assets/app.js` | `assets/app.js` |
| `/app/docs`, and `docs` is not a file | `docs/index.html` |
| `/app/notes/nte_1`, with `fallback: 'index.html'` | `index.html`, because the last segment has no `.` |
| `/app/notes/missing.js`, with a fallback | `404`, because the last segment has a `.` |

The routes refuse a path before they call the source. A segment that starts with `.` (`.`, `..`, `...`, `.env`), a
segment with `\`, an encoded `/` (`%2F`) or a control character (`%00`) gives `404`. The URI of the request removes
a plain `..` before the route sees it, so the path stays under the prefix. A path has 8 segments at most after the
prefix; `maxDepth:` changes the limit.

`DirectorySource` also checks the real path of the file. It gives `404` if a name in the real path starts with `.`,
so a short name of Windows such as `ENV~1` does not give `.env`. On Windows, each real name must also be the name in
the request. A segment that ends with `.` or a space also gives `404`, because Windows removes them.

## Options

| Option | Default | Effect |
|---|---|---|
| `index:` | `'index.html'` | The file of a folder, or `null` for none |
| `fallback:` | `null` | The file for a path with no file and no extension |
| `cache:` | `StaticFiles.cacheOf` | The `Cache-Control` of each file, or `null` for no header |
| `types:` | none | Content types by extension, in place of the built-in ones of `StaticFiles.contentTypes` |
| `csp:` | `null` | Sources to add to the `Content-Security-Policy` of an HTML file |
| `maxDepth:` | `8` | The maximum number of segments after the prefix |
| `name:` | `'StaticFiles'` | The name of the endpoints. Give a different name to each `StaticFiles` of the app |
| `precompressed:` | none | The content codings of the compressed copies, with their extensions, for example `StaticFiles.brotliAndGzip` |

`StaticFiles.cacheOf` gives `no-cache` to an HTML file, so the client asks again each time with its tag.
A file with a hash in its name, for example `app.3f9a1c2b.js`, gets `public, max-age=31536000, immutable`. Each
other file gets `public, max-age=3600`. A rule of the app can use it for the files that it does not change:

<!-- sample: ../samples/lib/guides/static_files.dart#cache -->
```dart
/// The cache rule of the front end: the default rule, and `no-store` for the configuration of the app.
String? frontEndCache(String path) => path == 'config.json' ? 'no-store' : StaticFiles.cacheOf(path);

/// The static files with the cache rule and one more content type.
StaticFiles frontEnd(FileSource source) => StaticFiles(
  '/app',
  source: source,
  cache: frontEndCache,
  types: const {'glb': 'model/gltf-binary'},
);
```

### Compressed copies

A build tool can write a Brotli and a gzip copy next to each file, for example `app.3f9a1c2b.js.br` and
`app.3f9a1c2b.js.gz`. With `precompressed:`, the routes send a copy to a client that accepts its coding. Nothing
compresses a file while the client waits:

<!-- sample: ../samples/lib/guides/static_files.dart#precompressed -->
```dart
/// The static files with the `.br` and `.gz` copies that the build of the front end makes, for example
/// `app.3f9a1c2b.js.br` next to `app.3f9a1c2b.js`.
List<Route<Object?, D>> compressedRoutes<D>(FileSource source) =>
    StaticFiles('/app', source: source, fallback: 'index.html', precompressed: StaticFiles.brotliAndGzip).routes<D>();
```

`StaticFiles.brotliAndGzip` is `{'br': '.br', 'gzip': '.gz'}`. The copies come from the same source, so they work
with `InMemoryFileSource` and `DirectorySource`. A file with no copy is sent as it is.

| Rule | Effect |
|---|---|
| The choice | The coding with the highest quality in `Accept-Encoding`. For the same quality, the order of the map: `br` before `gzip`. `x-gzip` is `gzip`, and `*` accepts each coding |
| `identity` | If `identity` (or `*`) has a higher quality than each copy, the client gets the file. `identity;q=0` does not refuse the file when no copy is there |
| The headers of a copy | `Content-Encoding` of the coding, the `Content-Type` of the file, `Last-Modified` of the copy |
| The `ETag` of a copy | The tag of the copy with the coding, for example `"5a1f-3c-br"`. It is never the tag of the file |
| `Vary` | Each response of the routes has `Vary: Accept-Encoding`, also the file and a `304`, so a cache keeps each variant apart |
| `304` | `If-None-Match` compares the tag of the variant that the client gets |
| A range | One range is a range of the bytes of the copy. A list of ranges gives the whole copy |
| The name of a copy | `/app/app.js.br` is a file too. It gets `application/octet-stream` and no `Content-Encoding` |
| `CompressionInterceptor` | It does not compress a response with a `Content-Encoding` again |

Without `precompressed:`, the routes do not look for a copy, and they add no `Vary: Accept-Encoding`. Each copy that
the routes look for is one more `stat` of the source.

### The security headers

The files get the [security headers](security.md#response-headers) of the API. The API keeps its strict
`Content-Security-Policy`, `default-src 'none'`, and a script or a style sheet does not need a policy. An HTML file
gets the HTML policy of the app, `default-src 'self'`, and `csp:` adds sources to it. `csp:` cannot change
`frame-ancestors`, `base-uri` or `object-src`.

## Issues and statuses

| Status | When |
|---|---|
| `200` | The file, with `ETag`, `Last-Modified`, `Cache-Control` and `Accept-Ranges: bytes` |
| `206` | One range of `Range`, with `Content-Range: bytes <start>-<end>/<size>`, or a list of ranges as `multipart/byteranges` |
| `304` | `If-None-Match` has the tag of the file, or the file did not change after `If-Modified-Since` |
| `404` | `NotFound`: no file, or a path that the routes refuse |
| `416` | Each range starts after the end of the file, with `Content-Range: bytes */<size>` |
| The status of the issue | The source gave a `Fail`, for example `Unavailable` gives `503` |

`If-None-Match` uses the weak comparison. If the request has `If-None-Match`, the routes ignore
`If-Modified-Since`.

The engine answers `Range`, as for [each download](streaming.md#downloads-and-ranges): the routes give the file as
a `RawPayload` with a `readRange` that reads only the bytes of each range from the source. A `Range` applies only
if `If-Range` is absent, has the same strong tag, or has the same date. `304` comes before a range. A list of
ranges, for example `bytes=0-1,4-5`, gives `206` with `multipart/byteranges`, one part for each range. A list of
more than 16 ranges, or with more than 2 ranges that overlap or go back, gives `200` with the whole file. A `Range`
that is not correct also gives `200`. A `HEAD` request gets the headers and the `Content-Length` of the file, and no
body.

## Tests

Give the routes an `InMemoryFileSource`, and send requests with `MkApp`:

<!-- sample: ../samples/test/static_files_test.dart#test -->
```dart
late MkApp<String> app;

setUp(() {
  app = MkApp(
    routes: frontEndRoutes<String>(source),
    deps: 'no dependencies',
    work: const UnitOfWork.none(reason: 'the files are in memory'),
  );
});

test('a hashed asset is immutable, and the client gets 304 with its tag', () async {
  final first = await app.send(MkRequest.get('/app/app.3f9a1c2b.js'));
  expect(first.status, 200);
  expect(first.headers['cache-control'], StaticFiles.immutable);
  final again = await app.send(MkRequest.get('/app/app.3f9a1c2b.js').header('if-none-match', first.headers['etag']!));
  expect(again.status, 304);
});

test('a page of the app gets index.html, and a dot segment gets 404', () async {
  final page = await app.send(MkRequest.get('/app/notes/nte_1'));
  expect(utf8.decode(page.bytes), contains('<script'));
  expect(page.headers['cache-control'], 'no-cache');
  expect((await app.send(MkRequest.get('/app/.env'))).status, 404);
});

test('a range gives 206', () async {
  final part = await app.send(MkRequest.get('/app/config.json').header('range', 'bytes=0-0'));
  expect((part.status, part.headers['content-range']), (206, 'bytes 0-0/17'));
});
```

A test of the copies sends `Accept-Encoding`:

<!-- sample: ../samples/test/static_files_test.dart#precompressed-test -->
```dart
final compressed = MkApp<String>(
  routes: compressedRoutes<String>(
    InMemoryFileSource({
      'app.js': utf8.encode('console.log("notes");'),
      'app.js.br': [0x8b, 0x0a, 0x80],
    }),
  ),
  deps: 'no dependencies',
  work: const UnitOfWork.none(reason: 'the files are in memory'),
);
final copy = await compressed.send(MkRequest.get('/app/app.js').header('accept-encoding', 'gzip, br'));
expect(copy.response.body.contentEncoding, 'br');
expect(copy.headers['etag'], endsWith('-br"'));
final plain = await compressed.send(MkRequest.get('/app/app.js'));
expect((plain.response.body.contentEncoding, utf8.decode(plain.bytes)), (null, 'console.log("notes");'));
```

## Limits

- A list of ranges has 16 ranges at most.
- A `CompressionInterceptor` does not compress a `206`, and a compressed file has no `Accept-Ranges`.
- The routes do not compress a file. They send only the copies of `precompressed:` that the build made.
- The routes have no authentication. Put a private file behind an endpoint of the app.
- Each depth of a path is one route: `maxDepth: 8` gives 9 routes.
