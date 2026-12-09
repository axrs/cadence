import 'dart:convert';
import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/diff_command.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';

const _changed = {
  'issues': <Object?>[],
  'versions': [
    {
      'version': '1',
      'state': 'changed',
      'breaking': ['GetProduct.responses.200: removed'],
      'nonBreaking': ['GetProduct.responses.304: added'],
    },
    {'version': '2', 'state': 'added'},
  ],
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

  Future<Checked<Map<String, String>>> oldFiles(Directory _, String _) async => const Pass({'1': '{"GetProduct": {}}'});

  Future<int> cli(List<String> arguments, FakeAppRunner runner, {SnapshotReader? read}) =>
      runCli(arguments, directory: dir, out: out, err: err, runner: runner, read: read ?? oldFiles);

  test('writes the old snapshots for the diff runner, which compares them with the app', () async {
    final runner = FakeAppRunner(const Pass(_changed));
    await cli(const ['diff', 'main'], runner);
    expect(File('${dir.path}/.dart_tool/cadence/diff/v1.snapshot.json').readAsStringSync(), '{"GetProduct": {}}');
    final (name, source) = runner.runs.single;
    expect(name, 'diff');
    expect(source, contains('const _folder = ".dart_tool/cadence/diff";'));
    expect(source, contains('ContractDiff.of(before, after)'));
  });

  test('marks each breaking change, and gives 1 if a change is breaking', () async {
    expect(await cli(const ['diff', 'main'], FakeAppRunner(const Pass(_changed))), exitProblem);
    expect(out.toString().split('\n'), [
      'Contract v1: changed since main. Breaking changes: 1. Changes that are not breaking: 1.',
      '  - breaking: GetProduct.responses.200: removed',
      '  - GetProduct.responses.304: added',
      'Contract v2: added since main.',
      'cadence diff: 1 breaking change(s) since main.',
      '',
    ]);
  });

  test('if no change is breaking, gives 0', () async {
    final runner = FakeAppRunner(
      const Pass({
        'issues': <Object?>[],
        'versions': [
          {'version': '1', 'state': 'same', 'breaking': <Object?>[], 'nonBreaking': <Object?>[]},
        ],
      }),
    );
    expect(await cli(const ['diff', 'HEAD~1'], runner), exitOk);
    expect(out.toString(), contains('Contract v1: no changes since HEAD~1.'));
    expect(out.toString(), contains('cadence diff: no breaking changes since HEAD~1.'));
  });

  test('if git cannot read the reference, gives the reason, and gives 1', () async {
    Future<Checked<Map<String, String>>> broken(Directory _, String _) async =>
        Fail(Issues.of(Issue(const Unavailable(), hint: const Because('git ls-tree nothing: bad ref'))));
    final runner = FakeAppRunner(const Pass(_changed));
    expect(await cli(const ['diff', 'nothing'], runner, read: broken), exitProblem);
    expect(err.toString(), contains('bad ref'));
    expect(runner.runs, isEmpty);
  });

  for (final arguments in [
    ['diff'],
    ['diff', 'a', 'b'],
    ['diff', '--output=x'],
  ]) {
    test('${arguments.join(' ')} is a wrong use, and gives 64', () async {
      expect(await cli(arguments, FakeAppRunner(const Pass(_changed))), exitUsage);
    });
  }

  group('gitSnapshots', () {
    Future<void> git(List<String> arguments) async {
      final result = await Process.run('git', arguments, workingDirectory: dir.path);
      expect(result.exitCode, 0, reason: '${result.stderr}');
    }

    test('reads each snapshot file of the reference, by version', () async {
      await Directory('${dir.path}/test/contracts').create(recursive: true);
      await File('${dir.path}/test/contracts/v1.snapshot.json').writeAsString('{"a": 1}');
      await File('${dir.path}/test/contracts/v2.snapshot.json').writeAsString('{"b": "échoué ✓"}');
      await File('${dir.path}/test/contracts/notes.md').writeAsString('no');
      await git(['init', '-q']);
      await git(['add', '.']);
      // Do not sign the commit. The global configuration of git can sign with a key that asks the user.
      await git([
        ...['-c', 'user.name=test', '-c', 'user.email=test@example.invalid', '-c', 'commit.gpgsign=false'],
        ...['commit', '-q', '-m', 'one'],
      ]);
      await File('${dir.path}/test/contracts/v1.snapshot.json').writeAsString('{"a": 9}');
      expect((await gitSnapshots(dir, 'HEAD') as Pass<Map<String, String>>).value, {
        '1': '{"a": 1}',
        '2': '{"b": "échoué ✓"}',
      }, reason: 'the text is UTF-8, not the code page of the system');
      expect(await gitSnapshots(dir, 'nothing'), isA<Fail<Map<String, String>>>());
      expect(await gitSnapshots(dir, '--output=x'), isA<Fail<Map<String, String>>>());
    });
  });

  test(
    'the real diff runner flags an endpoint of the example shop that the app does not have now',
    tags: 'e2e',
    () async {
      final now = File('${shopDirectory.path}/test/contracts/v1.snapshot.json').readAsStringSync();
      final snapshot = jsonDecode(now) as Map<String, Object?>;
      final before = {...snapshot, 'GetProductOld': snapshot['GetProduct']};
      final config = (await loadCadenceConfig(directory: shopDirectory) as Pass<CadenceConfig>).value;
      final code = await diff(
        config,
        'main',
        directory: shopDirectory,
        runner: const DartAppRunner(),
        out: out,
        err: err,
        read: (ref, directory) async => Pass({'1': jsonEncode(before)}),
      );
      expect((err.toString(), code), ('', exitProblem));
      expect(
        out.toString(),
        allOf(
          contains('Contract v1: changed since main. Breaking changes: 1.'),
          contains('  - breaking: removed /GetProductOld'),
        ),
      );
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
