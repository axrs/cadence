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

  group('the example shop with the dev root', () {
    final service = shopDirectory.absolute;
    final appFile = File('${service.path}/lib/cadence_dev_test_app.dart');
    final script = File('${service.path}/.dart_tool/cadence/dev_test.dart');
    late int port;
    late StringBuffer out;
    late DevServer server;
    late Future<int> running;
    late HttpClient client;

    // The app function of the test. Only this test imports the file, so a change does not break other tests.
    Future<void> writeApp(String body, {String marker = 'class DevTestMarker {}'}) => appFile.writeAsString('''
import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_service/shop_service.dart';

Checked<App<ShopRoot, ShopDeps>> buildDevTestApp(
  ShopRoot root, {
  required Authenticator<ShopDeps> auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
}) $body

$marker
''');

    const builds = '=> buildShopApp(root, auth: auth, security: security);';

    Future<void> until(String line, {int from = 0}) async {
      for (var wait = 0; !out.toString().substring(from).contains(line); wait++) {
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

    setUp(() async {
      await writeApp(builds);
      final config = CadenceConfig(
        app: FunctionRef(Uri.parse('package:shop_service/cadence_dev_test_app.dart'), 'buildDevTestApp'),
        tooling: FunctionRef(Uri.parse('package:shop_service/roots.dart'), 'toolingRoot'),
        dev: FunctionRef(Uri.parse('package:shop_service/roots.dart'), 'devRoot'),
        devAuth: FunctionRef(Uri.parse('package:shop_service/roots.dart'), 'devAuthenticator'),
      );
      await script.parent.create(recursive: true);
      await script.writeAsString(devRunnerSource(config));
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
      if (appFile.existsSync()) await appFile.delete();
    });

    test(
      'serves with the relaxed security and the authenticator of auth.dev',
      () async {
        await until('Listening on');
        // The relaxed security gives a startup warning.
        expect(out.toString(), contains('/settings/security'));
        expect(await status('GET', '/products/prd_1'), 200);
        // The caller is a publisher, so the request gets to the body, and the empty body gives 400.
        expect(await status('POST', '/products', token: 'local-publisher'), 400);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'reloads on a change, and keeps the old app when the app does not build or the code does not compile',
      () async {
        await until('Listening on');
        var mark = out.length;
        await writeApp('$builds // A change.');
        await until('cadence dev: reloaded.', from: mark);

        mark = out.length;
        await writeApp("=> Fail(Issues.single(const Required(), hint: const Because('a test failure')));");
        await until('the app did not build, so the old app continues to serve', from: mark);
        expect(out.toString().substring(mark), contains('  - cadence.required: a test failure'));
        expect(await status('GET', '/products/prd_1'), 200);

        mark = out.length;
        await writeApp('=> buildShopApp(root, auth: auth, security: security'); // No ');'.
        await until('the code does not compile, so the old app continues to serve', from: mark);
        expect(out.toString().substring(mark), contains('cadence_dev_test_app.dart'));
        expect(await status('GET', '/products/prd_1'), 200);

        mark = out.length;
        await writeApp(builds);
        await until('cadence dev: reloaded.', from: mark);
        expect(await status('GET', '/products/prd_1'), 200);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'starts the runner again when the VM cannot reload a change',
      () async {
        await until('Listening on');
        final mark = out.length;
        // A hot reload cannot change a class into an enum.
        await writeApp(builds, marker: 'enum DevTestMarker { a }');
        await until('so the runner starts again', from: mark);
        await until('Listening on', from: mark);
        expect(await status('GET', '/products/prd_1'), 200);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });
}
