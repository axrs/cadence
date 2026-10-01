import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

const shop = '''
app: package:shop_service/build_shop_app.dart#buildShopApp
roots:
  tooling: package:shop_service/roots.dart#toolingRoot
''';

/// An [AppRunner] that gives the [result], and keeps the name and the source of each run.
final class FakeAppRunner implements AppRunner {
  FakeAppRunner(this.result);

  final Checked<Map<String, Object?>> result;
  final runs = <(String, String)>[];

  @override
  Future<Checked<Map<String, Object?>>> run(String name, String source, Directory directory) async {
    runs.add((name, source));
    return result;
  }
}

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

  Future<int> cli(List<String> arguments, Map<String, Object?> result) =>
      runCli(arguments, directory: dir, out: out, err: err, runner: FakeAppRunner(Pass(result)));

  group('runCli', () {
    test('with no command, writes the usage, and gives 0', () async {
      expect(await cli(const [], const {}), exitOk);
      expect(out.toString(), contains('Usage: cadence <command>'));
    });

    test('an unknown command writes the usage, and gives 64', () async {
      expect(await cli(const ['deploy'], const {}), exitUsage);
      expect(err.toString(), contains('unknown command or option: deploy'));
    });

    test('a configuration with problems writes each issue, and gives 78', () async {
      await File('${dir.path}/cadence.yaml').writeAsString('app: x');
      expect(await cli(const ['check'], const {}), exitConfig);
      expect(err.toString(), contains('cadence.yaml has problems. Issues: 2.'));
      expect(err.toString(), contains('  - cadence.invalid_format at /app: give package:'));
      expect(err.toString(), contains('  - cadence.required at /roots'));
    });
  });

  group('cadence check', () {
    test('runs the check runner of the configuration', () async {
      final runner = FakeAppRunner(const Pass({'issues': [], 'snapshots': []}));
      await runCli(const ['check'], directory: dir, out: out, err: err, runner: runner);
      final (name, source) = runner.runs.single;
      expect(name, 'check');
      expect(source, contains("import 'package:shop_service/build_shop_app.dart' as app_library;"));
      expect(source, contains("import 'package:shop_service/roots.dart' as root_library;"));
      expect(source, contains('await root_library.toolingRoot()'));
      expect(source, contains('app_library.buildShopApp;'));
    });

    test('if the app builds and each snapshot is current, gives 0', () async {
      final code = await cli(
        const ['check'],
        {
          'issues': const [],
          'warnings': const [
            {'code': 'cadence.required', 'pointer': '/settings/work', 'reason': 'work: no unit of work is set'},
          ],
          'snapshots': const [
            {'version': '1', 'file': 'test/contracts/v1.snapshot.json', 'state': 'current'},
          ],
        },
      );
      expect(code, exitOk);
      expect(out.toString().split('\n'), [
        'App.build: the app builds.',
        'App.build gave 1 warning(s):',
        '  - cadence.required at /settings/work: work: no unit of work is set',
        'Contract snapshot v1: current (test/contracts/v1.snapshot.json).',
        'cadence check: no issues.',
        '',
      ]);
    });

    test('lists every issue of the build, and gives 1', () async {
      final code = await cli(
        const ['check'],
        {
          'issues': const [
            {
              'code': 'cadence.authentication_required',
              'pointer': '/routes/CreateProduct',
              'reason': 'CreateProduct: a',
            },
            {'code': 'cadence.invalid_format', 'pointer': '/settings/paging', 'reason': 'paging: b'},
          ],
        },
      );
      expect(code, exitProblem);
      expect(out.toString().split('\n'), [
        'App.build found 2 issue(s):',
        '  - cadence.authentication_required at /routes/CreateProduct: CreateProduct: a',
        '  - cadence.invalid_format at /settings/paging: paging: b',
        'The app does not build, so the check did not compare the contract snapshots.',
        'cadence check: 2 build issue(s), 0 snapshot(s) not current.',
        '',
      ]);
    });

    test('lists each change of a snapshot that is missing or not current, and gives 1', () async {
      final code = await cli(
        const ['check'],
        {
          'issues': const [],
          'snapshots': const [
            {
              'version': '1',
              'file': 'test/contracts/v1.snapshot.json',
              'state': 'changed',
              'breaking': ['removed /GetProduct/x'],
              'nonBreaking': ['added /GetProduct/y'],
            },
            {'version': '2', 'file': 'test/contracts/v2.snapshot.json', 'state': 'missing'},
          ],
        },
      );
      expect(code, exitProblem);
      expect(out.toString(), contains('v1.snapshot.json is not current. Breaking changes: 1.'));
      expect(out.toString(), contains('  - breaking: removed /GetProduct/x\n  - added /GetProduct/y\n'));
      expect(out.toString(), contains('there is no test/contracts/v2.snapshot.json'));
      expect(out.toString(), contains('cadence check: 0 build issue(s), 2 snapshot(s) not current.'));
    });

    test('if a function of the configuration does not agree with its contract, gives 78', () async {
      expect(await cli(const ['check'], const {'error': 'NoSuchMethodError: toolingRoot'}), exitConfig);
      expect(err.toString(), contains('NoSuchMethodError: toolingRoot'));
    });

    test('if the runner gives no result, writes its output, and gives 1', () async {
      final runner = FakeAppRunner(
        Fail(Issues.of(Issue(const Unavailable(), hint: const Because('the runner stopped: a compile error')))),
      );
      expect(await runCli(const ['check'], directory: dir, out: out, err: err, runner: runner), exitProblem);
      expect(err.toString(), contains('the runner stopped: a compile error'));
    });
  });

  test(
    'cadence check is green on the example shop',
    () async {
      final shop = Directory('../../examples/shop/shop_service');
      final code = await runCli(const ['check'], directory: shop, out: out, err: err);
      expect(err.toString(), isEmpty);
      expect(code, exitOk, reason: '$out');
      expect(out.toString(), contains('Contract snapshot v1: current'));
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
