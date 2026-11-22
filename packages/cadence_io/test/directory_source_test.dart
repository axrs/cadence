import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// Makes a link at [link] to [target]. Gives `false` if the system does not let the test make links.
bool _link(String link, String target) {
  try {
    Link(link).createSync(target);
    return true;
  } on FileSystemException {
    return false;
  }
}

void main() {
  late Directory temp;
  late String root;
  late MkApp<String> app;

  MkApp<String> appOf(DirectorySource source) => MkApp<String>(
    routes: StaticFiles('/app', source: source).routes<String>(),
    dependencies: 'deps',
    work: const UnitOfWork.none(reason: 'a test of the files of a folder'),
  );

  setUp(() {
    temp = Directory.systemTemp.createTempSync('cadence_directory_source_');
    root = '${temp.path}${Platform.pathSeparator}site';
    Directory('$root${Platform.pathSeparator}docs').createSync(recursive: true);
    File('$root${Platform.pathSeparator}index.html').writeAsStringSync('<h1>Site</h1>');
    File('$root${Platform.pathSeparator}docs${Platform.pathSeparator}numbers.txt').writeAsStringSync('0123456789');
    File('${temp.path}${Platform.pathSeparator}secret.txt').writeAsStringSync('secret');
    app = appOf(DirectorySource(root));
  });

  tearDown(() => temp.deleteSync(recursive: true));

  test('stat gives the size, the time and a strong tag, and read gives the bytes', () async {
    final source = DirectorySource(root);
    final info = (await source.stat('docs/numbers.txt')).valueOrNull!;
    expect(info.size, 10);
    expect(info.etag, matches(RegExp(r'^"a-[0-9a-f]+"$')));
    final stream = (await source.read('docs/numbers.txt', range: const ByteRange(2, 4))).valueOrNull!;
    expect(utf8.decode(await stream.expand((chunk) => chunk).toList()), '234');
    expect((await source.stat('docs')).valueOrNull, isNull);
    expect((await source.stat('missing.txt')).valueOrNull, isNull);
    expect((await source.read('missing.txt')).issuesOrNull, isNotNull);
  });

  test('a file gives 200, a range 206, and the tag 304', () async {
    final first = await app.send(MkRequest.get('/app/docs/numbers.txt'));
    expect((first.status, utf8.decode(first.bytes)), (200, '0123456789'));
    expect(first.headers['last-modified'], isNotNull);
    final part = await app.send(MkRequest.get('/app/docs/numbers.txt').header('range', 'bytes=7-'));
    expect((part.status, utf8.decode(part.bytes), part.headers['content-range']), (206, '789', 'bytes 7-9/10'));
    final again = await app.send(
      MkRequest.get('/app/docs/numbers.txt').header('if-none-match', first.headers['etag']!),
    );
    expect(again.status, 304);
    expect(utf8.decode((await app.send(MkRequest.get('/app'))).bytes), '<h1>Site</h1>');
  });

  test('a gzip copy in the folder goes to a client that accepts gzip, with its own tag', () async {
    final copy = gzip.encode(utf8.encode('0123456789'));
    File('$root${Platform.pathSeparator}docs${Platform.pathSeparator}numbers.txt.gz').writeAsBytesSync(copy);
    final files = MkApp<String>(
      routes: StaticFiles(
        '/app',
        source: DirectorySource(root),
        precompressed: StaticFiles.brotliAndGzip,
      ).routes<String>(),
      dependencies: 'deps',
      work: const UnitOfWork.none(reason: 'a test of the files of a folder'),
    );
    final zipped = await files.send(MkRequest.get('/app/docs/numbers.txt').header('accept-encoding', 'br, gzip'));
    expect((zipped.status, zipped.response.body.contentEncoding), (200, 'gzip'));
    expect(zipped.bytes, copy);
    expect(utf8.decode(gzip.decode(zipped.bytes)), '0123456789');
    expect(zipped.headers['etag'], endsWith('-gzip"'));
    final plain = await files.send(MkRequest.get('/app/docs/numbers.txt'));
    expect((plain.response.body.contentEncoding, utf8.decode(plain.bytes)), (null, '0123456789'));
    expect(plain.headers['etag'], isNot(zipped.headers['etag']));
  });

  test('a missing file, a dot segment and a name with ":" give 400 or 404', () async {
    // The engine refuses a dot segment next to `%2F` or `%5C` with 400. The URI removes `%2e%2e`.
    for (final (path, status) in [
      ('/app/missing.txt', 404),
      ('/app/%2e%2e/secret.txt', 404),
      ('/app/docs/%2e%2e%2F%2e%2e%2Fsecret.txt', 400),
      ('/app/docs%5C..%5C..%5Csecret.txt', 400),
      ('/app/index.html%3A%3A%24DATA', 404),
    ]) {
      expect((await app.send(MkRequest.get(path))).status, status, reason: path);
    }
    final source = DirectorySource(root);
    for (final path in ['../secret.txt', 'docs/../../secret.txt', r'..\secret.txt', 'C:/secret.txt', '']) {
      expect((await source.stat(path)).valueOrNull, isNull, reason: path);
    }
  });

  test('a link out of the root gives no file, also with followLinks', () async {
    final link = '$root${Platform.pathSeparator}secret.txt';
    if (!_link(link, '${temp.path}${Platform.pathSeparator}secret.txt')) {
      markTestSkipped('The system does not let the test make a link.');
      return;
    }
    expect((await app.send(MkRequest.get('/app/secret.txt'))).status, 404);
    expect((await appOf(DirectorySource(root, followLinks: true)).send(MkRequest.get('/app/secret.txt'))).status, 404);
  });

  test('a link in the root gives the file only with followLinks', () async {
    final link = '$root${Platform.pathSeparator}numbers.txt';
    if (!_link(link, '$root${Platform.pathSeparator}docs${Platform.pathSeparator}numbers.txt')) {
      markTestSkipped('The system does not let the test make a link.');
      return;
    }
    expect((await app.send(MkRequest.get('/app/numbers.txt'))).status, 404);
    final follows = appOf(DirectorySource(root, followLinks: true));
    expect(utf8.decode((await follows.send(MkRequest.get('/app/numbers.txt'))).bytes), '0123456789');
  });

  test('a root that is not there gives 500, and a later request finds the root', () async {
    final later = '${temp.path}${Platform.pathSeparator}later';
    final source = DirectorySource(later);
    expect((await source.stat('index.html')).issuesOrNull?.first.kind, isA<Unexpected>());
    Directory(later).createSync();
    File('$later${Platform.pathSeparator}index.html').writeAsStringSync('x');
    expect((await source.stat('index.html')).valueOrNull?.size, 1);
  });
}
