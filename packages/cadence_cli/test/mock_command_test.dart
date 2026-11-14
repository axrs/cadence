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
      // `localhost` can give only `::1`. A client of `127.0.0.1`, for example a container, must also connect.
      expect(source, contains('HttpServer.bind(InternetAddress.loopbackIPv4, port)'));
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
}
