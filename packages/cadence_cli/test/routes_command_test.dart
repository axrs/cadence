import 'dart:convert';
import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';

const _listing = {
  'routes': [
    {
      'method': 'GET',
      'path': '/products/{productId}',
      'endpoint': 'GetProduct',
      'authentication': 'none',
      'scopes': <String>[],
      'idempotency': 'none',
    },
  ],
  'warnings': <Object?>[],
};

void main() {
  late Directory dir;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_cli_');
    await File('${dir.path}/cadence.yaml').writeAsString(shop);
    out = StringBuffer();
    err = StringBuffer();
  });
  tearDown(() => dir.delete(recursive: true));

  Future<int> cli(List<String> arguments, FakeAppRunner runner) =>
      runCli(arguments, directory: dir, out: out, err: err, runner: runner);

  FakeAppRunner listing() =>
      FakeAppRunner(const Pass({'issues': [], 'listing': _listing, 'text': 'METHOD  PATH\nGET     /products'}));

  test('runs the routes runner of the configuration', () async {
    final runner = listing();
    await cli(const ['routes'], runner);
    final (name, source) = runner.runs.single;
    expect(name, 'routes');
    expect(source, contains("import 'package:shop_service/build_shop_app.dart' as app_library;"));
    expect(source, contains('final listing = all;'));
    expect(source, isNot(contains('cadence_test')));
  });

  test('with --anonymous, the runner lists only the anonymous routes', () async {
    final runner = listing();
    await cli(const ['routes', '--anonymous'], runner);
    expect(runner.runs.single.$2, contains('RouteListing(all.anonymous, warnings: all.warnings)'));
  });

  test('writes the listing as a table, and gives 0', () async {
    expect(await cli(const ['routes'], listing()), exitOk);
    expect(out.toString(), 'METHOD  PATH\nGET     /products\n');
  });

  test('with --json, writes the listing as JSON, and gives 0', () async {
    expect(await cli(const ['routes', '--json'], listing()), exitOk);
    expect(jsonDecode(out.toString()), _listing);
  });

  test('if the app does not build, lists every issue, and gives 1', () async {
    final runner = FakeAppRunner(
      const Pass({
        'issues': [
          {'code': 'cadence.required', 'pointer': '/routes/GetProduct', 'reason': 'GetProduct: a'},
          {'code': 'cadence.required', 'pointer': '/settings/work', 'reason': 'work: b'},
        ],
      }),
    );
    expect(await cli(const ['routes'], runner), exitProblem);
    expect(out.toString(), isEmpty);
    expect(err.toString().split('\n'), [
      'App.build found 2 issue(s), so there is no listing of the routes:',
      '  - cadence.required at /routes/GetProduct: GetProduct: a',
      '  - cadence.required at /settings/work: work: b',
      '',
    ]);
  });

  test('if a function of the configuration does not agree with its contract, gives 78', () async {
    expect(await cli(const ['routes'], FakeAppRunner(const Pass({'error': 'NoSuchMethodError'}))), exitConfig);
    expect(err.toString(), contains('cadence routes could not build the app with package:shop_service'));
  });

  test(
    'cadence routes --anonymous --json lists the anonymous routes of the example shop',
    () async {
      final code = await runCli(
        const ['routes', '--anonymous', '--json'],
        directory: shopDirectory,
        out: out,
        err: err,
      );
      expect(err.toString(), isEmpty);
      expect(code, exitOk);
      final routes = (jsonDecode(out.toString()) as Map<String, Object?>)['routes']! as List<Object?>;
      final endpoints = [for (final route in routes.cast<Map<String, Object?>>()) route['endpoint']];
      expect(endpoints, contains('GetProduct'));
      expect(endpoints, isNot(contains('CreateProduct')));
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
