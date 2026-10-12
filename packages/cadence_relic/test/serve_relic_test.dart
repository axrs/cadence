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
          contains('Listening on ${server.url}'),
        ),
      );
      expect(await statusOf(server.url.resolve('/hello')), 204);
      expect(await statusOf(server.url.resolve('/missing')), 404);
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

    test('if the port does not open, gives a Fail with Unavailable', () async {
      final taken = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(taken.close);
      final err = StringBuffer();
      final started = await startRelic(buildHello, port: taken.port, out: StringBuffer(), err: err);
      expect(started.issuesOrNull?.single.kind, isA<Unavailable>());
      expect(err.toString(), contains('The server did not open localhost:${taken.port}'));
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
