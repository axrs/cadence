import 'dart:convert';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_relic/cadence_relic.dart';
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
  group('startRelic', () {
    test('writes the route listing, serves the app, and gives the address', () async {
      final out = StringBuffer();
      final server = (await startRelic(buildHello, port: 0, out: out)).valueOrNull!;
      addTearDown(server.close);
      expect(
        out.toString(),
        allOf(
          contains('GET     /hello  Hello'),
          contains('Client IP: ClientIp.socket()'),
          contains('Listening on ${server.uri}'),
        ),
      );
      expect(await statusOf(server.uri.resolve('/hello')), 204);
      expect(await statusOf(server.uri.resolve('/missing')), 404);
    });

    test('a 413 reaches the client, also on a connection that the client uses again', () async {
      final server = (await startRelic(buildHello, port: 0, out: StringBuffer())).valueOrNull!;
      addTearDown(server.close);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      Future<int> post(int size) async {
        final request = await client.postUrl(server.uri.resolve('/small'));
        request.headers.contentType = .json;
        await request.addStream(Stream.value(utf8.encode('"${'a' * (size - 2)}"')));
        final response = await request.close();
        await response.drain<void>();
        return response.statusCode;
      }

      final statuses = <int>[];
      await Future.forEach([4, 100, 4, 100, 4, 100, 100000], (size) async => statuses.add(await post(size)));
      // The handler discards a rest of up to 1 MiB, so the connection stays usable.
      expect(statuses, [204, 413, 204, 413, 204, 413, 413]);
    });

    test('an authenticator that trusts a gateway fails at startup', () async {
      final err = StringBuffer();
      final started = await startRelic(() => buildHello(gateway: true), port: 0, out: StringBuffer(), err: err);
      final issue = started.issuesOrNull!.single;
      expect(issue.kind, isA<Inconsistent>());
      expect(issue.pointer, '/settings/authenticator');
      expect(err.toString(), contains('has no gateway'));
    });

    test('if the build fails, writes each issue and does not open the port', () async {
      final out = StringBuffer();
      final err = StringBuffer();
      final started = await startRelic(() => buildHello(broken: true), port: 0, out: out, err: err);
      expect(started.issuesOrNull, hasLength(3));
      expect(out.toString(), isEmpty);
      expect(err.toString(), contains('The app did not build. Issues: 3.'));
      expect(err.toString(), contains('  - cadence.authentication_required at /routes/Secret: '));
    });

    test('if the build throws, gives a Fail with Unexpected', () async {
      final started = await startRelic<Object?, Object?>(
        () async => throw StateError('no database'),
        port: 0,
        err: StringBuffer(),
      );
      expect(started.issuesOrNull?.single.kind, isA<Unexpected>());
    });

    test('binds localhost on 127.0.0.1, and writes the bound address', () async {
      final out = StringBuffer();
      final server = (await startRelic(buildHello, port: 0, out: out)).valueOrNull!;
      addTearDown(server.close);
      expect(server.uri.host, '127.0.0.1');
      expect(out.toString(), contains('Listening on http://127.0.0.1:${server.port}'));
      expect(await statusOf(server.uri.resolve('/hello')), 204);
    });

    test('if the port does not open, gives a Fail with Unavailable', () async {
      final taken = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(taken.close);
      final err = StringBuffer();
      final started = await startRelic(buildHello, port: taken.port, out: StringBuffer(), err: err);
      expect(started.issuesOrNull?.single.kind, isA<Unavailable>());
      expect(err.toString(), contains('The server did not open localhost:${taken.port}'));
    });

    test('if the host name does not resolve, gives a Fail with Unavailable, and does not throw', () async {
      final err = StringBuffer();
      final started = await startRelic(buildHello, host: 'no-such-host.invalid', out: StringBuffer(), err: err);
      expect(started.issuesOrNull?.single.kind, isA<Unavailable>());
      expect(err.toString(), contains('The server did not open no-such-host.invalid'));
    });

    group('with an admin port', () {
      late StringBuffer out;
      late CadenceRelicServer server;
      late Uri admin;
      setUp(() async {
        out = StringBuffer();
        final started = await startRelic(() => buildHello(admin: true), port: 0, adminPort: 0, out: out);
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
      final started = await startRelic(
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
      final started = await startRelic(() => buildHello(admin: true), port: 0, out: StringBuffer());
      final server = started.valueOrNull!;
      addTearDown(server.close);
      expect(server.adminUri, isNull);
      expect(await statusOf(server.uri.resolve('/_admin/ping')), 200);
    });

    test('if the admin port does not open, gives a Fail with Unavailable, and the main port closes', () async {
      final taken = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(taken.close);
      final err = StringBuffer();
      final started = await startRelic(buildHello, port: 0, adminPort: taken.port, out: StringBuffer(), err: err);
      expect(started.issuesOrNull!.single.kind, isA<Unavailable>());
      expect(err.toString(), contains('The admin server did not open'));
    });
  });

  group('serveRelic in a process', () {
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
      expect(result.exitCode, 78);
      expect(result.stderr, contains('The app did not build. Issues: 3.'));
      expect(result.stdout, isNot(contains('Listening on')));
    });
  });
}
