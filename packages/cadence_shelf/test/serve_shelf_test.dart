import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:test/test.dart';

import 'fixtures/hello_app.dart';

Future<int> statusOf(Uri url) async {
  final client = HttpClient();
  try {
    return (await (await client.getUrl(url)).close()).statusCode;
  } finally {
    client.close(force: true);
  }
}

void main() {
  group('startShelf', () {
    test('writes the route listing, serves the app, and gives the address', () async {
      final out = StringBuffer();
      final started = await startShelf(buildHello, port: 0, out: out);
      final server = started.valueOrNull!;
      addTearDown(server.close);
      expect(out.toString(), allOf(contains('GET     /hello  Hello'), contains('Listening on ${server.uri}')));
      expect(await statusOf(server.uri.resolve('/hello')), 204);
      expect(server.port, allOf(isNot(0), server.uri.port));
      expect(await statusOf(server.uri.resolve('/missing')), 404);
    });

    test('an authenticator that trusts a gateway fails at startup', () async {
      final err = StringBuffer();
      final started = await startShelf(() => buildHello(gateway: true), port: 0, out: StringBuffer(), err: err);
      final issue = started.issuesOrNull!.single;
      expect(issue.kind, isA<Inconsistent>());
      expect(issue.pointer, '/settings/authenticator');
      expect(err.toString(), contains('has no gateway'));
    });

    test('if the build fails, writes each issue and does not open the port', () async {
      final out = StringBuffer();
      final err = StringBuffer();
      final started = await startShelf(() => buildHello(broken: true), port: 0, out: out, err: err);
      expect(started.issuesOrNull, hasLength(3));
      expect(out.toString(), isEmpty);
      expect(err.toString(), contains('The app did not build. Issues: 3.'));
      expect(err.toString(), contains('  - cadence.authentication_required at /routes/Secret: '));
    });

    test('if the build throws, gives a Fail with Unexpected', () async {
      final err = StringBuffer();
      final started = await startShelf<Object?, Object?>(() => throw StateError('no db'), port: 0, err: err);
      expect(started.issuesOrNull!.single.kind, isA<Unexpected>());
      expect(err.toString(), contains('cadence.unexpected'));
    });

    test('binds localhost on 127.0.0.1, and writes the bound address', () async {
      final out = StringBuffer();
      final server = (await startShelf(buildHello, port: 0, out: out)).valueOrNull!;
      addTearDown(server.close);
      expect(server.uri.host, '127.0.0.1');
      expect(out.toString(), contains('Listening on http://127.0.0.1:${server.port}'));
      expect(await statusOf(server.uri.resolve('/hello')), 204);
    });

    test('if the port does not open, gives a Fail with Unavailable', () async {
      final taken = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => taken.close(force: true));
      final err = StringBuffer();
      final started = await startShelf(
        buildHello,
        host: InternetAddress.loopbackIPv4,
        port: taken.port,
        out: StringBuffer(),
        err: err,
      );
      expect(started.issuesOrNull!.single.kind, isA<Unavailable>());
      expect(err.toString(), contains('The server did not open'));
    });

    group('with an admin port', () {
      late StringBuffer out;
      late CadenceShelfServer server;
      late Uri admin;
      setUp(() async {
        out = StringBuffer();
        final started = await startShelf(() => buildHello(admin: true), port: 0, adminPort: 0, out: out);
        server = started.valueOrNull!;
        addTearDown(server.close);
        admin = server.adminUri!;
      });

      test('the log names the admin routes', () {
        expect(out.toString(), contains('Admin routes on ${admin.resolve('/_admin')}'));
      });

      test('the admin port serves only the admin paths', () async {
        expect(await statusOf(admin.resolve('/_admin/ping')), 200);
        expect(await statusOf(admin.resolve('/hello')), 404);
      });

      test('the main port refuses the admin paths', () async {
        expect(await statusOf(server.uri.resolve('/_admin/ping')), 404);
        expect(await statusOf(server.uri.resolve('/hello')), 204);
      });

      test('stop closes the admin port', () async {
        expect(await server.stop(), isTrue);
        expect(() => statusOf(admin.resolve('/_admin/ping')), throwsA(isA<SocketException>()));
      });
    });

    test('the main port refuses an admin path after a path version', () async {
      final started = await startShelf(
        () => buildHello(admin: true, versioned: true),
        port: 0,
        adminPort: 0,
        out: StringBuffer(),
      );
      final server = started.valueOrNull!;
      addTearDown(server.close);
      expect(await statusOf(server.uri.resolve('/v1/_admin/ping')), 404);
      expect(await statusOf(server.uri.resolve('/v1/hello')), 204);
      expect(await statusOf(server.adminUri!.resolve('/v1/_admin/ping')), 200);
      expect(await server.stop(), isTrue);
    });

    test('with no admin port, the admin routes use the main port', () async {
      final started = await startShelf(() => buildHello(admin: true), port: 0, out: StringBuffer());
      final server = started.valueOrNull!;
      addTearDown(server.close);
      expect(server.adminUri, isNull);
      expect(await statusOf(server.uri.resolve('/_admin/ping')), 200);
    });

    test('if the admin port does not open, gives a Fail with Unavailable, and the main port closes', () async {
      final taken = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => taken.close(force: true));
      final err = StringBuffer();
      final started = await startShelf(
        buildHello,
        host: InternetAddress.loopbackIPv4,
        port: 0,
        adminPort: taken.port,
        out: StringBuffer(),
        err: err,
      );
      expect(started.issuesOrNull!.single.kind, isA<Unavailable>());
      expect(err.toString(), contains('The admin server did not open'));
    });
  });

  group('serveShelf in a process', () {
    test('serves the app until the process stops', () async {
      final process = await Process.start(Platform.resolvedExecutable, ['test/fixtures/serve_ok.dart']);
      addTearDown(process.kill);
      final lines = process.stdout.transform(utf8.decoder).transform(const LineSplitter());
      final listening = await lines
          .firstWhere((line) => line.startsWith('Listening on '))
          .timeout(const Duration(seconds: 60));
      final url = Uri.parse(listening.substring('Listening on '.length));
      expect(await statusOf(url.resolve('/hello')), 204);
    });

    test('exits with 78 and lists each issue if the build fails', () async {
      final result = await Process.run(Platform.resolvedExecutable, [
        'test/fixtures/serve_broken.dart',
      ]).timeout(const Duration(seconds: 60));
      expect(result.exitCode, exitConfig);
      expect(result.stderr, contains('The app did not build. Issues: 3.'));
      expect(result.stdout, isNot(contains('Listening on')));
    });
  });
}
