import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

void main() {
  late Directory directory;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('cadence_create_');
    out = StringBuffer();
    err = StringBuffer();
  });

  tearDown(() => directory.delete(recursive: true));

  test('parse reads the name and the runtime, and refuses wrong options', () {
    final options = CreateOptions.parse(['my_notes', '--runtime', 'shelf'])!;
    expect((options.name, options.runtime), ('my_notes', 'shelf'));
    expect(CreateOptions.parse(['my_notes'])!.runtime, 'shelf');
    expect(CreateOptions.parse(['--runtime=lambda', 'x'])!.runtime, 'lambda');
    expect(CreateOptions.parse(['x', '--db', 'postgres'])!.db, 'postgres');
    expect(CreateOptions.parse(['x', '--db=postgres'])!.db, 'postgres');
    expect(CreateOptions.parse(['x', '--db', 'sqlite'])!.db, 'sqlite');
    expect(CreateOptions.parse(['x'])!.db, isNull);
    expect(CreateOptions.parse(['x', '--runtime', 'lambda', '--infra', 'cdk'])!.infra, 'cdk');
    expect(CreateOptions.parse(['x', '--cadence-path', '../cadence'])!.cadencePath, '../cadence');
    expect(CreateOptions.parse(['x', '--cadence-path=c'])!.cadencePath, 'c');
    expect(CreateOptions.parse(['x'])!.cadencePath, isNull);
    for (final arguments in [
      <String>[],
      ['a', 'b'],
      ['a', '--db'],
      ['a', '--runtime'],
      ['a', '--runtime='],
      ['a', '--db='],
      ['a', '--db', 'postgres', '--db', 'postgres'],
      ['a', '--infra', 'cdk'],
      ['a', '--runtime', 'lambda', '--infra', 'pulumi'],
      ['a', '--cadence-path'],
      ['a', '--cadence-path='],
    ]) {
      expect(CreateOptions.parse(arguments), isNull, reason: '$arguments');
    }
  });

  test('a wrong name or a runtime with no template gives 64, and writes no file', () async {
    Future<int> run(List<String> arguments) =>
        runCli(['create', ...arguments], directory: directory, out: out, err: err);
    expect(await run(['MyNotes']), exitUsage);
    expect('$err', contains('the name MyNotes is not snake case'));
    expect(await run(['notes', '--runtime', 'vercel']), exitUsage);
    expect(
      '$err',
      contains(
        'no template for the runtime vercel. The templates are: shelf, shelf with --db postgres, shelf with --db sqlite, dart_frog, lambda, server, relic.',
      ),
    );
    expect(await run(['notes', '--db', 'mysql']), exitUsage);
    expect('$err', contains('no template for the runtime shelf with --db mysql.'));
    expect(await run(['notes', '--color']), exitUsage);
    expect(await run(['notes', '--cadence-path', directory.path]), exitUsage);
    expect('$err', contains('is not a checkout of cadence: it has no packages/cadence/pubspec.yaml.'));
    expect(directory.listSync(), isEmpty);
  });

  test('checkoutPackages gives the absolute path of each package of the checkout, by its name', () {
    final packages = checkoutPackages('../..').valueOrNull!;
    expect(packages.keys, containsAll(['cadence', 'cadence_contract', 'cadence_shelf', 'cadence_test']));
    expect(packages['cadence'], endsWith('/packages/cadence'));
    expect(packages['cadence'], isNot(contains(r'\')));
    expect(Directory(packages['cadence']!).isAbsolute, isTrue);
  });

  test(
    'cadence create --cadence-path writes a project on the packages of the checkout, and its tests pass',
    () async {
      final code = await runCli(
        ['create', 'my_notes', '--cadence-path', Directory('../..').absolute.path],
        directory: directory,
        out: out,
        err: err,
      );
      expect(code, exitOk, reason: '$err');
      final workspace = File('${directory.path}/my_notes/pubspec.yaml').readAsStringSync();
      expect(workspace, contains('dependency_overrides:'));
      expect(workspace, contains(RegExp(r'cadence_shelf:\n    path: .*/packages/cadence_shelf')));
      final tested = await dartStep(['test'], '${directory.path}/my_notes/my_notes_service');
      expect(tested.valueOrNull?.$1, 0, reason: '${tested.valueOrNull?.$2}');
    },
    tags: 'e2e',
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test('a folder that is not empty, or a step that fails, gives 1', () async {
    File('${directory.path}/notes/keep.txt').createSync(recursive: true);
    expect(
      await create(
        const CreateOptions(name: 'notes'),
        directory: directory,
        out: out,
        err: err,
      ),
      exitProblem,
    );
    expect('$err', contains('is not empty'));

    final ran = <List<String>>[];
    Future<Checked<(int, String)>> failing(List<String> arguments, String folder) async {
      ran.add(arguments);
      return const Pass((65, 'no network'));
    }

    final code = await create(
      const CreateOptions(name: 'other'),
      directory: directory,
      out: out,
      err: err,
      step: failing,
    );
    expect(code, exitProblem);
    expect(ran, [
      ['pub', 'get'],
    ]);
    expect('$err', contains('dart pub get gave 65.\nno network'));
  });
}
