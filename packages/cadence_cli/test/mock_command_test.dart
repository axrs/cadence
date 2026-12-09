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

    test('serves the mock runner on the port', () async {
      final runner = FakeAppRunner(const Pass(<String, Object?>{}));
      expect(await cli(['--port', '9000', '--seed', '7', '--cors', 'http://localhost:3000'], runner), exitOk);
      expect(runner.runs.single.$1, 'mock');
      expect(runner.environments, [
        {'PORT': '9000'},
      ]);
    });

    test('the mock runner has the tooling root, the seed and the CORS origin', () async {
      final runner = FakeAppRunner(const Pass(<String, Object?>{}));
      await cli(['--port', '9000', '--seed', '7', '--cors', 'http://localhost:3000'], runner);
      expect(
        runner.runs.single.$2,
        allOf(
          contains('await root_library.toolingRoot()'),
          contains('Pass(value: final app) => mockApp(app, seed: 7)'),
          contains('_serve(app_library.buildShopApp, auth: auth_library.devAuthenticator);'),
          contains("cors: Cors.allow(origins: {'http://localhost:3000'}"),
          // `localhost` can give only `::1`. A client of `127.0.0.1`, for example a container, must also connect.
          contains('HttpServer.bind(InternetAddress.loopbackIPv4, port)'),
        ),
      );
    });

    for (final arguments in [
      ['--port', 'x'],
      ['--seed', '1.5'],
      ['--cors', 'localhost:3000'],
      ['--cors', 'http://localhost:3000/app'],
    ]) {
      test('mock ${arguments.join(' ')} gives 64, and runs nothing', () async {
        final runner = FakeAppRunner(const Pass(<String, Object?>{}));
        expect(await cli(arguments, runner), exitUsage);
        expect(runner.runs, isEmpty);
      });
    }
  });
}
