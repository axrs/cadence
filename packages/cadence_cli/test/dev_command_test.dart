import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';

void main() {
  late Directory dir;
  late StringBuffer err;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_cli_');
    err = StringBuffer();
  });
  tearDown(() => dir.delete(recursive: true));

  Future<int> cli(String yaml, FakeAppRunner runner) async {
    await File('${dir.path}/cadence.yaml').writeAsString(yaml);
    return runCli(const ['dev'], directory: dir, out: StringBuffer(), err: err, runner: runner);
  }

  test('serves the dev runner, and gives its exit code', () async {
    final runner = FakeAppRunner(const Pass(<String, Object?>{}), exitCode: 1);
    expect(await cli(shop, runner), 1);
    final (name, source) = runner.runs.single;
    expect(name, 'dev');
    expect(source, contains("import 'package:shop_service/roots.dart' as root_library;"));
    expect(source, contains('await root_library.devRoot()'));
    expect(source, contains('(auth_library.devAuthenticator as Function)(root)'));
    expect(source, contains('#security: const SecurityPolicy.relaxed(environment: Environment.local)'));
    expect(source, contains("registerExtension('ext.cadence.rebuild'"));
  });

  test('with no auth.dev, makes each caller anonymous', () async {
    final runner = FakeAppRunner(const Pass(<String, Object?>{}));
    final yaml = shop.substring(0, shop.indexOf('auth:'));
    expect(await cli(yaml, runner), exitOk);
    final source = runner.runs.single.$2;
    expect(source, contains('final Object? auth = const _Anonymous();'));
    expect(source, isNot(contains('auth_library')));
  });

  test('with no dev root, gives 78', () async {
    final runner = FakeAppRunner(const Pass(<String, Object?>{}));
    const yaml =
        'app: package:shop_service/build_shop_app.dart#buildShopApp\n'
        'roots:\n  tooling: package:shop_service/roots.dart#toolingRoot\n';
    expect(await cli(yaml, runner), exitConfig);
    expect(err.toString(), contains('cadence.required at /roots/dev'));
    expect(runner.runs, isEmpty);
  });

  test(
    'serves the example shop with the dev root, and reloads when a source file changes',
    () async {
      final config = (await CadenceConfig.load(shopDirectory)).valueOrNull!;
      final service = shopDirectory.absolute;
      final script = File('${service.path}/.dart_tool/cadence/dev_test.dart');
      await script.parent.create(recursive: true);
      await script.writeAsString(devRunnerSource(config));
      final socket = await ServerSocket.bind('localhost', 0);
      final port = socket.port;
      await socket.close();
      final out = StringBuffer();
      final server = DevServer(script, service, dart: Platform.resolvedExecutable, out: out, err: out, port: port);
      final running = server.run();
      final client = HttpClient();
      final roots = File('${service.path}/lib/roots.dart');
      final text = await roots.readAsString();

      Future<void> until(String line) async {
        for (var wait = 0; !out.toString().contains(line); wait++) {
          if (wait > 1200) {
            fail('No line "$line" in:\n$out');
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }

      Future<int> status(String method, String path, {String? token}) async {
        final request = await client.open(method, 'localhost', port, path);
        if (token != null) request.headers.set('authorization', 'Bearer $token');
        if (method == 'POST') {
          request.headers.contentType = ContentType.json;
          request.write('{}');
        }
        final response = await request.close();
        await response.drain<void>();
        return response.statusCode;
      }

      try {
        await until('Listening on');
        // The relaxed security gives a startup warning.
        expect(out.toString(), contains('/settings/security'));
        expect(await status('GET', '/products/prd_1'), 200);
        // The caller is a publisher, so the request gets to the body, and the empty body gives 400.
        expect(await status('POST', '/products', token: 'local-publisher'), 400);

        await roots.writeAsString(text);
        await until('cadence dev: reloaded.');
        expect(await status('GET', '/products/prd_1'), 200);
      } finally {
        client.close(force: true);
        server.stop();
        await running;
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
