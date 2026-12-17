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

/// The reason to skip the tests of links, or `false` if the system lets the test make a link.
final Object _noLinks = _canLink() ? false : 'The system does not let the test make a link.';

/// Makes a link in a temporary folder, and gives `true` if the system lets the test make it.
bool _canLink() {
  final folder = Directory.systemTemp.createTempSync('links');
  final made = _link('${folder.path}${Platform.pathSeparator}link', folder.path);
  folder.deleteSync(recursive: true);
  return made;
}

void main() {
  late Directory temp;
  late String root;
  late MkApp<String> app;

  MkApp<String> appOf(DirectorySource source) => MkApp<String>(
    routes: StaticFiles('/app', source: source).routes<String>(),
    deps: 'deps',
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

  test('stat gives the size and a strong tag', () async {
    final info = (await DirectorySource(root).stat('docs/numbers.txt')).valueOrNull!;
    expect(info.size, 10);
    expect(info.etag, matches(RegExp(r'^"a-[0-9a-f]+"$')));
  });

  test('read gives the bytes of a range', () async {
    final stream = (await DirectorySource(root).read('docs/numbers.txt', range: const ByteRange(2, 4))).valueOrNull!;
    expect(utf8.decode(await stream.expand((chunk) => chunk).toList()), '234');
  });

  test('stat gives no file for a folder or a missing file, and read gives issues', () async {
    final source = DirectorySource(root);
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

  group('with a gzip copy in the folder', () {
    late List<int> copy;
    late MkApp<String> files;
    setUp(() {
      copy = gzip.encode(utf8.encode('0123456789'));
      File('$root${Platform.pathSeparator}docs${Platform.pathSeparator}numbers.txt.gz').writeAsBytesSync(copy);
      files = MkApp<String>(
        routes: StaticFiles(
          '/app',
          source: DirectorySource(root),
          precompressed: StaticFiles.brotliAndGzip,
        ).routes<String>(),
        deps: 'deps',
        work: const UnitOfWork.none(reason: 'a test of the files of a folder'),
      );
    });

    test('a client that accepts gzip gets the copy, with its own tag', () async {
      final zipped = await files.send(MkRequest.get('/app/docs/numbers.txt').header('accept-encoding', 'br, gzip'));
      expect((zipped.status, zipped.response.body.contentEncoding), (200, 'gzip'));
      expect(zipped.bytes, copy);
      expect(utf8.decode(gzip.decode(zipped.bytes)), '0123456789');
      expect(zipped.headers['etag'], endsWith('-gzip"'));
    });

    test('another client gets the plain file, with another tag', () async {
      final zipped = await files.send(MkRequest.get('/app/docs/numbers.txt').header('accept-encoding', 'gzip'));
      final plain = await files.send(MkRequest.get('/app/docs/numbers.txt'));
      expect((plain.response.body.contentEncoding, utf8.decode(plain.bytes)), (null, '0123456789'));
      expect(plain.headers['etag'], isNot(zipped.headers['etag']));
    });
  });

  // The engine refuses a dot segment next to `%2F` or `%5C` with 400. The URI removes `%2e%2e`.
  for (final (path, status) in [
    ('/app/missing.txt', 404),
    ('/app/%2e%2e/secret.txt', 404),
    ('/app/docs/%2e%2e%2F%2e%2e%2Fsecret.txt', 400),
    ('/app/docs%5C..%5C..%5Csecret.txt', 400),
    ('/app/index.html%3A%3A%24DATA', 404),
    ('/app/index.html.', 404),
    ('/app/index.html%20', 404),
  ]) {
    test('$path gives $status', () async {
      expect((await app.send(MkRequest.get(path))).status, status);
    });
  }

  for (final path in ['../secret.txt', 'docs/../../secret.txt', r'..\secret.txt', 'C:/secret.txt', '']) {
    test('stat of "$path" gives no file', () async {
      expect((await DirectorySource(root).stat(path)).valueOrNull, isNull);
    });
  }

  test('a link out of the root gives no file, also with followLinks', skip: _noLinks, () async {
    _link('$root${Platform.pathSeparator}secret.txt', '${temp.path}${Platform.pathSeparator}secret.txt');
    expect((await app.send(MkRequest.get('/app/secret.txt'))).status, 404);
    expect((await appOf(DirectorySource(root, followLinks: true)).send(MkRequest.get('/app/secret.txt'))).status, 404);
  });

  test('a link in the root gives the file only with followLinks', skip: _noLinks, () async {
    _link(
      '$root${Platform.pathSeparator}numbers.txt',
      '$root${Platform.pathSeparator}docs${Platform.pathSeparator}numbers.txt',
    );
    expect((await app.send(MkRequest.get('/app/numbers.txt'))).status, 404);
    final follows = appOf(DirectorySource(root, followLinks: true));
    expect(utf8.decode((await follows.send(MkRequest.get('/app/numbers.txt'))).bytes), '0123456789');
  });

  test('a short name of Windows does not give a hidden file', () async {
    final sep = Platform.pathSeparator;
    File('$root$sep.env').writeAsStringSync('SECRET=1');
    Directory('$root$sep.git').createSync();
    File('$root$sep.git${sep}config').writeAsStringSync('[core]');
    if (!File('$root${sep}ENV~1').existsSync()) return markTestSkipped('The file system has no short names.');
    for (final path in ['/app/ENV~1', '/app/env~1', '/app/GIT~1/config', '/app/INDEX~1.HTM']) {
      expect((await app.send(MkRequest.get(path))).status, 404, reason: path);
    }
    expect((await app.send(MkRequest.get('/app/INDEX.HTML'))).status, 200);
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
