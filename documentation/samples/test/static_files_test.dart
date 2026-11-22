import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/guides/static_files.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  // #docregion test
  late MkApp<String> app;

  setUp(() {
    app = MkApp(
      routes: frontEndRoutes<String>(source),
      dependencies: 'no dependencies',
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
  // #enddocregion test

  test('the cache rule and the types of the app', () async {
    final custom = MkApp<String>(
      routes: frontEnd(InMemoryFileSource.text({'config.json': '{}', 'cube.glb': 'x'})).routes<String>(),
      dependencies: 'no dependencies',
      work: const UnitOfWork.none(reason: 'the files are in memory'),
    );
    expect((await custom.send(MkRequest.get('/app/config.json'))).headers['cache-control'], 'no-store');
    expect((await custom.send(MkRequest.get('/app/cube.glb'))).contentType.toString(), 'model/gltf-binary');
  });
}
