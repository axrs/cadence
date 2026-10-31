import 'dart:convert';
import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';

/// The configuration of the shop for the tests.
const kShopConfig = '''
app: package:shop_service/build_shop_app.dart#buildShopApp
roots:
  tooling: package:shop_service/roots.dart#toolingRoot
auth:
  dev: package:shop_service/roots.dart#devAuthenticator
''';

void main() {
  group('the options', () {
    late Directory dir;
    late StringBuffer err;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('cadence_cli_');
      err = StringBuffer();
      await File('${dir.path}/cadence.yaml').writeAsString(kShopConfig);
    });
    tearDown(() => dir.delete(recursive: true));

    Future<int> cli(List<String> arguments, FakeAppRunner runner) =>
        runCli(['mock', ...arguments], directory: dir, out: StringBuffer(), err: err, runner: runner);

    test('serves the mock runner with the tooling root, the seed, the port and the CORS origin', () async {
      final runner = FakeAppRunner(const Pass(<String, Object?>{}));
      expect(await cli(['--port', '9000', '--seed', '7', '--cors', 'http://localhost:3000'], runner), exitOk);
      final [(name, source)] = runner.runs;
      expect(name, 'mock');
      expect(runner.environments, [
        {'PORT': '9000'},
      ]);
      expect(source, contains('await root_library.toolingRoot()'));
      expect(source, contains('Pass(value: final app) => mockApp(app, seed: 7)'));
      expect(source, contains('_serve(app_library.buildShopApp, auth: auth_library.devAuthenticator);'));
      expect(source, contains("cors: Cors.allow(origins: {'http://localhost:3000'}"));
    });

    test('a wrong port, seed or origin gives 64', () async {
      final runner = FakeAppRunner(const Pass(<String, Object?>{}));
      final codes = [
        for (final arguments in [
          ['--port', 'x'],
          ['--seed', '1.5'],
          ['--cors', 'localhost:3000'],
          ['--cors', 'http://localhost:3000/app'],
        ])
          await cli(arguments, runner),
      ];
      expect(codes, everyElement(exitUsage));
      expect(runner.runs, isEmpty);
    });
  });

  group('the example shop', () {
    final service = shopDirectory.absolute;
    final script = File('${service.path}/.dart_tool/cadence/mock_test.dart');
    late int port;
    late StringBuffer out;
    late DevServer server;
    late Future<int> running;
    late HttpClient client;

    Future<void> until(String line) async {
      for (var wait = 0; !out.toString().contains(line); wait++) {
        if (wait > 1200) fail('No line "$line" in:\n$out');
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }

    Future<(int, Object?, HttpHeaders)> send(
      String method,
      String path, {
      Map<String, String> headers = const {},
      Object? body,
    }) async {
      final request = await client.open(method, 'localhost', port, path);
      headers.forEach(request.headers.set);
      if (body != null) {
        request.headers.contentType = .json;
        request.write(jsonEncode(body));
      }
      final response = await request.close();
      final text = await response.transform(utf8.decoder).join();
      return (response.statusCode, text.isEmpty ? null : jsonDecode(text), response.headers);
    }

    setUp(() async {
      final config = CadenceConfig(
        app: FunctionRef(Uri.parse('package:shop_service/build_shop_app.dart'), 'buildShopApp'),
        tooling: FunctionRef(Uri.parse('package:shop_service/roots.dart'), 'toolingRoot'),
        devAuth: FunctionRef(Uri.parse('package:shop_service/roots.dart'), 'devAuthenticator'),
      );
      await script.parent.create(recursive: true);
      await script.writeAsString(mockRunnerSource(config, seed: 3, cors: 'http://localhost:3000'));
      final socket = await ServerSocket.bind('localhost', 0);
      port = socket.port;
      await socket.close();
      out = StringBuffer();
      server = DevServer(script, service, dart: Platform.resolvedExecutable, out: out, err: out, port: port);
      running = server.run();
      client = HttpClient();
    });

    tearDown(() async {
      client.close(force: true);
      server.stop();
      await running;
    });

    test(
      'serves a documented response, Prefer chooses an other status, and a wrong request gets 422',
      () async {
        await until('Listening on');
        final (status, body, _) = await send('GET', '/products/prd_1');
        expect(status, 200);
        expect((body! as Map<String, Object?>).keys, containsAll(['id', 'name', 'price']));

        final (missing, problem, _) = await send('GET', '/products/prd_1', headers: {'prefer': 'code=404'});
        expect((missing, (problem! as Map<String, Object?>)['status']), (404, 404));

        final publisher = {'authorization': 'Bearer local-publisher', 'idempotency-key': 'key-1'};
        final (invalid, _, _) = await send('POST', '/products', headers: publisher, body: <String, Object?>{});
        expect(invalid, 422);

        final (preflight, _, headers) = await send(
          'OPTIONS',
          '/products/prd_1',
          headers: {
            'origin': 'http://localhost:3000',
            'access-control-request-method': 'GET',
            'access-control-request-headers': 'prefer',
          },
        );
        expect(preflight, 204);
        expect(headers.value('access-control-allow-headers'), contains('prefer'));
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });
}
