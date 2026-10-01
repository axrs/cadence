import 'dart:async';
import 'dart:convert';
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
    expect(source, contains('serveShelf<Object?, Object?>('));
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
    'the dev runner serves the example shop with the dev root and the relaxed security',
    () async {
      final config = (await CadenceConfig.load(shopDirectory)).valueOrNull!;
      final script = File('${shopDirectory.absolute.path}/.dart_tool/cadence/dev_test.dart');
      await script.parent.create(recursive: true);
      await script.writeAsString(devRunnerSource(config));
      final socket = await ServerSocket.bind('localhost', 0);
      final port = socket.port;
      await socket.close();
      final process = await Process.start(
        Platform.resolvedExecutable,
        ['run', script.path],
        workingDirectory: shopDirectory.absolute.path,
        environment: {'PORT': '$port'},
      );
      final output = StringBuffer();
      final listening = Completer<void>();
      process.stdout.transform(utf8.decoder).listen((text) {
        output.write(text);
        if (output.toString().contains('Listening on') && !listening.isCompleted) listening.complete();
      });
      process.stderr.transform(utf8.decoder).listen(output.write);
      final client = HttpClient();
      try {
        await listening.future.timeout(const Duration(minutes: 1), onTimeout: () => fail('$output'));
        expect(output.toString(), contains('/settings/security'));

        final get = await (await client.get('localhost', port, '/products/prd_1')).close();
        expect(get.statusCode, 200);
        await get.drain<void>();

        final post = await client.post('localhost', port, '/products');
        post.headers
          ..set('authorization', 'Bearer local-publisher')
          ..contentType = ContentType.json;
        post.write('{}');
        final created = await post.close();
        // The caller is a publisher, so the request gets to the body, and the empty body gives 400.
        expect(created.statusCode, 400);
        await created.drain<void>();
      } finally {
        client.close(force: true);
        process.kill();
        await process.exitCode;
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
