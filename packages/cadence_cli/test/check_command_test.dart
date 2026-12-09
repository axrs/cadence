import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/run_cli.dart';
import 'package:cadence_cli/src/templates/shelf_template.g.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';

/// The result of a check where the app builds with a warning, and the snapshot is current.
const _currentResult = <String, Object?>{
  'issues': [],
  'warnings': [
    {'code': 'cadence.required', 'pointer': '/settings/work', 'reason': 'work: no unit of work is set'},
  ],
  'snapshots': [
    {'version': '1', 'file': 'test/contracts/v1.snapshot.json', 'state': 'current'},
  ],
};

/// The result of a check where the app does not build, with two issues.
const _buildIssues = <String, Object?>{
  'issues': [
    {'code': 'cadence.authentication_required', 'pointer': '/routes/CreateProduct', 'reason': 'CreateProduct: a'},
    {'code': 'cadence.invalid_format', 'pointer': '/settings/paging', 'reason': 'paging: b'},
  ],
};

/// The result of a check with a snapshot that changed, and a snapshot that is missing.
const _oldSnapshots = <String, Object?>{
  'issues': [],
  'snapshots': [
    {
      'version': '1',
      'file': 'test/contracts/v1.snapshot.json',
      'state': 'changed',
      'breaking': ['removed /GetProduct/x'],
      'nonBreaking': ['added /GetProduct/y'],
    },
    {'version': '2', 'file': 'test/contracts/v2.snapshot.json', 'state': 'missing'},
  ],
};

/// The result of a check with `--samples`, where each sample agrees with its rules.
const _agreedSamples = <String, Object?>{
  'issues': [],
  'snapshots': [],
  'samples': [
    {'name': 'the request of GetProduct', 'problems': <String>[]},
    {'name': 'OutgoingProduct', 'problems': <String>[]},
  ],
};

/// The result of a check with `--samples`, with three problems in two of three samples.
const _sampleProblems = <String, Object?>{
  'issues': [],
  'snapshots': [],
  'samples': [
    {
      'name': 'the request of ListCodes',
      'problems': ['no sample at "/query/code": Give examples to the rule'],
    },
    {
      'name': 'OutgoingCode',
      'problems': ['sample 0: toData failed: cadence.unexpected', 'sample 1: x'],
    },
    {'name': 'OutgoingTag', 'problems': <String>[]},
  ],
};

void main() {
  late Directory dir;
  late StringBuffer out;
  late StringBuffer err;
  late Checked<List<LintFinding>> lintResult;
  late List<List<String>> lintRuns;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_cli_');
    await File('${dir.path}/cadence.yaml').writeAsString(shop);
    out = StringBuffer();
    err = StringBuffer();
    lintResult = const Pass([]);
    lintRuns = [];
  });
  tearDown(() => dir.delete(recursive: true));

  Future<int> cli(List<String> arguments, Map<String, Object?> result) => runCli(
    arguments,
    directory: dir,
    out: out,
    err: err,
    runner: FakeAppRunner(Pass(result)),
    lints: (folders) async {
      lintRuns.add(folders);
      return lintResult;
    },
  );

  group('runCli', () {
    test('with no command, writes the usage, and gives 0', () async {
      expect(await cli(const [], const {}), exitOk);
      expect(out.toString(), contains('Usage: cadence <command>'));
    });

    test('an unknown command names the command, does not write the usage, and gives 64', () async {
      expect(await cli(const ['deploy'], const {}), exitUsage);
      expect('$err', 'cadence: there is no command deploy. Run cadence --help to see the commands.\n');
    });

    test('-h writes the usage', () async {
      expect(await cli(const ['-h'], const {}), exitOk);
      expect('$out', contains('Usage: cadence <command>'));
    });

    for (final arguments in [
      ['help', 'create'],
      ['create', '--help'],
      ['create', 'my_notes', '-h'],
    ]) {
      test('${arguments.join(' ')} writes the help of create only', () async {
        expect(await cli(arguments, const {}), exitOk);
        expect('$out', allOf(startsWith('Usage of cadence create:\n  create <name>'), isNot(contains('  dev '))));
      });
    }

    test('help job writes the help of the job commands', () async {
      expect(await cli(const ['help', 'job'], const {}), exitOk);
      expect('$out', allOf(contains('job enqueue'), contains('job discard'), isNot(contains('  jobs '))));
    });

    test('help of an unknown command gives 64', () async {
      expect(await cli(const ['help', 'deploy'], const {}), exitUsage);
      expect('$err', contains('there is no command deploy'));
    });

    test('--version writes the versions', () async {
      expect(await cli(const ['--version'], const {}), exitOk);
      expect('$out', startsWith('cadence_cli $cliVersion'));
      expect(
        versionText(const {'cadence': '0.1.1', 'cadence_cli': '9.9.9'}),
        'cadence_cli $cliVersion\ncadence 0.1.1 (pubspec.lock)',
      );
    });

    test('a command with no argument gives an example and the help of its command', () async {
      expect(await cli(const ['create'], const {}), exitUsage);
      expect(
        '$err',
        startsWith('cadence create needs an argument, for example cadence create my_notes.\nUsage of cadence create:'),
      );
      expect('$err', isNot(contains('Usage: cadence <command>')));
    });

    test('a wrong option writes the help of its command only', () async {
      expect(await cli(const ['routes', '--sideways'], const {}), exitUsage);
      expect('$err', allOf(startsWith('cadence routes: the option --sideways is unknown'), contains('  routes ')));
      expect('$err', isNot(contains('  create <name>')));
    });

    for (final arguments in [
      ['check', '--json'],
      ['routes', '--all'],
      ['routes', '--json', '--json'],
    ]) {
      test('${arguments.join(' ')} gives 64', () async {
        expect(await cli(arguments, const {}), exitUsage);
      });
    }

    test('a configuration with problems writes each issue, and gives 78', () async {
      await File('${dir.path}/cadence.yaml').writeAsString('app: x');
      expect(await cli(const ['check'], const {}), exitConfig);
      expect(err.toString(), contains('cadence.yaml has problems. Issues: 2.'));
      expect(
        err.toString(),
        contains('  - cadence.invalid_format at /app: The value names no function. Give package:'),
      );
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
      final code = await cli(const ['check'], _currentResult);
      expect(code, exitOk);
      expect(out.toString().split('\n'), [
        'App.build: the app builds.',
        'App.build gave 1 warning(s):',
        '  - cadence.required at /settings/work: work: no unit of work is set',
        'cadence_lints: no findings.',
        'Contract snapshot v1: current (test/contracts/v1.snapshot.json).',
        'cadence check: no issues.',
        '',
      ]);
    });

    test('if the namespace of App.build is not the namespace of cadence.yaml, gives 1', () async {
      await File('${dir.path}/cadence.yaml').writeAsString('$shop\nnamespace: cadence\n');
      final code = await cli(const ['check'], const {'issues': [], 'namespace': 'shop', 'snapshots': []});
      expect(code, exitProblem);
      expect(
        out.toString(),
        contains('The namespace of App.build is "shop", but the namespace of cadence.yaml is "cadence".'),
      );
      expect(out.toString(), contains('cadence check: 1 build issue(s)'));
    });

    test('if cadence.yaml gives no namespace, the check takes the namespace of App.build', () async {
      final code = await cli(const ['check'], const {'issues': [], 'namespace': 'shop', 'snapshots': []});
      expect(code, exitOk, reason: '$out');
      expect(out.toString(), isNot(contains('The namespace of App.build')));
    });

    test('if the two namespaces are the same, the check passes', () async {
      await File('${dir.path}/cadence.yaml').writeAsString('$shop\nnamespace: shop\n');
      final code = await cli(const ['check'], const {'issues': [], 'namespace': 'shop', 'snapshots': []});
      expect(code, exitOk, reason: '$out');
    });

    test('runs the lints on the lib folder of the service', () async {
      await cli(const ['check'], const {'issues': [], 'snapshots': []});
      expect(lintRuns.single.single, endsWith('${Platform.pathSeparator}lib'));
    });

    test('lists each finding of the lints, and gives 1', () async {
      lintResult = Pass([
        LintFinding(path: '${dir.path}/lib/a.dart', line: 3, column: 5, rule: 'avoid_throw_in_handler', message: 'm'),
      ]);
      final code = await cli(const ['check'], const {'issues': [], 'snapshots': []});
      expect(code, exitProblem);
      expect(out.toString().split('\n'), [
        'App.build: the app builds.',
        'cadence_lints found 1 problem(s):',
        '  - ${dir.path}/lib/a.dart:3:5 avoid_throw_in_handler: m',
        'cadence check: 0 build issue(s), 1 lint problem(s), 0 snapshot(s) not current.',
        '',
      ]);
    });

    test('if the lints cannot run, gives 1', () async {
      lintResult = Fail(Issues.single(const Unexpected('analyzer')));
      final code = await cli(const ['check'], const {'issues': [], 'snapshots': []});
      expect(code, exitProblem);
      expect(out.toString(), contains('cadence_lints could not run: cadence.unexpected.'));
    });

    test('lists every issue of the build, and gives 1', () async {
      final code = await cli(const ['check'], _buildIssues);
      expect(code, exitProblem);
      expect(out.toString().split('\n'), [
        'App.build found 2 issue(s):',
        '  - cadence.authentication_required at /routes/CreateProduct: CreateProduct: a',
        '  - cadence.invalid_format at /settings/paging: paging: b',
        'The app does not build, so the check did not compare the contract snapshots.',
        'cadence_lints: no findings.',
        'cadence check: 2 build issue(s), 0 lint problem(s), 0 snapshot(s) not current.',
        '',
      ]);
    });

    test('lists each change of a snapshot that is missing or not current, and gives 1', () async {
      final code = await cli(const ['check'], _oldSnapshots);
      expect(code, exitProblem);
      expect(
        '$out',
        allOf(
          contains('v1.snapshot.json is not current. Breaking changes: 1.'),
          contains('  - breaking: removed /GetProduct/x\n  - added /GetProduct/y\n'),
          contains('there is no test/contracts/v2.snapshot.json'),
          contains('cadence check: 0 build issue(s), 0 lint problem(s), 2 snapshot(s) not current.'),
        ),
      );
    });

    test('with --samples, the runner checks the samples, and agreed samples give 0', () async {
      final runner = FakeAppRunner(const Pass(_agreedSamples));
      final code = await runCli(
        const ['check', '--samples'],
        directory: dir,
        out: out,
        err: err,
        runner: runner,
        lints: (_) async => const Pass([]),
      );
      expect(code, exitOk);
      expect(runner.runs.singleOrNull?.$2, contains('const _withSamples = true;'));
      expect(out.toString(), contains('--samples: 2 request(s) and contract(s) agree with their rules.\n'));
    });

    test('without --samples, the runner does not check the samples', () async {
      final runner = FakeAppRunner(const Pass({'issues': [], 'snapshots': []}));
      await runCli(
        const ['check'],
        directory: dir,
        out: out,
        err: err,
        runner: runner,
        lints: (_) async => const Pass([]),
      );
      expect(runner.runs.singleOrNull?.$2, contains('const _withSamples = false;'));
      expect(out.toString(), isNot(contains('--samples')));
    });

    test('with --samples, lists each problem by its request or contract, and gives 1', () async {
      final code = await cli(const ['check', '--samples'], _sampleProblems);
      expect(code, exitProblem);
      expect(
        out.toString(),
        contains(
          '--samples found 3 problem(s) in 2 of 3 request(s) and contract(s):\n'
          '  the request of ListCodes:\n'
          '    - no sample at "/query/code": Give examples to the rule\n'
          '  OutgoingCode:\n'
          '    - sample 0: toData failed: cadence.unexpected\n'
          '    - sample 1: x\n',
        ),
      );
      expect(out.toString(), endsWith('0 snapshot(s) not current, 3 sample problem(s).\n'));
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
    'cadence check --samples is green on the example shop',
    tags: 'e2e',
    () async {
      final code = await runCli(const ['check', '--samples'], directory: shopDirectory, out: out, err: err);
      expect(err.toString(), isEmpty);
      expect(code, exitOk, reason: '$out');
      expect(out.toString(), contains('Contract snapshot v1: current'));
      expect(out.toString(), contains('request(s) and contract(s) agree with their rules.'));
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
