import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/create_command.dart';
import 'package:cadence_cli/src/templates/project_template.dart';
import 'package:cadence_cli/src/templates/shelf_template.g.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/delete_folder.dart';

void main() {
  late Directory directory;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('cadence_create_');
    out = StringBuffer();
    err = StringBuffer();
  });

  tearDown(() => deleteFolder(directory));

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
    expect('$err', contains('The name MyNotes is not snake case. Use a name such as my_notes.\n'));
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
    expect('$err', contains('is not a checkout of cadence. It has no packages/cadence/pubspec.yaml.\n'));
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
      String read(String path) => File('${directory.path}/my_notes/$path').readAsStringSync();
      // The paths of this machine are in pubspec_overrides.yaml, which git ignores, and not in pubspec.yaml.
      expect(read('pubspec.yaml'), isNot(contains('dependency_overrides')));
      final workspace = read('pubspec_overrides.yaml');
      expect(workspace, contains(RegExp(r'cadence_shelf:\n    path: .*/packages/cadence_shelf')));
      expect(read('.gitignore'), contains('pubspec_overrides.yaml'));
      // The CI checks out cadence and writes its own overrides, and the README tells a colleague to do the same.
      expect(
        read('.github/workflows/ci.yaml'),
        allOf(
          contains('repository: axrs/cadence'),
          contains('path: ../cadence/packages/%s'),
          contains('cadence_shelf'),
        ),
      );
      expect(read('README.md'), contains('## The packages of cadence'));
      // The project overrides only the packages that it uses.
      expect(workspace, isNot(contains('cadence_test_gen:')));
      expect(workspace, isNot(contains('cadence_aws:')));
      final tested = await dartStep('${directory.path}/my_notes/my_notes_service', ['test']);
      expect(tested.valueOrNull?.$1, 0, reason: '${tested.valueOrNull?.$2}');
    },
    tags: 'e2e',
    timeout: const Timeout(Duration(minutes: 5)),
  );

  test('neededPackages keeps the packages that the project names, and the packages that they depend on', () {
    final paths = checkoutPackages('../..').valueOrNull!;
    final files = renderTemplate(shelfTemplate, 'my_notes').valueOrNull!;
    final needed = neededPackages(files, paths);
    expect(needed.keys, containsAll(['cadence', 'cadence_contract', 'cadence_shelf', 'cadence_test', 'cadence_lints']));
    expect(needed.keys, isNot(contains('cadence_test_gen')));
    expect(needed.keys, isNot(contains('cadence_aws')));
    expect(needed['cadence'], paths['cadence']);
    // The packages of a dependency are needed too: cadence_shelf needs cadence_io.
    expect(needed.keys, contains('cadence_io'));
    // A package that `cadence add` can add is needed too.
    expect(needed.keys, contains('cadence_webhooks'));
  });

  test('cadence create on a Dart that is too old gives 1 with the versions, and writes no file', () async {
    expect(dartTooOld('3.10.7 (stable) (Tue Dec 2 2025) on "windows_x64"'), contains('this is 3.10.7'));
    expect(dartTooOld('3.11.0 (stable)'), isNull);
    expect(dartTooOld('3.14.2 (stable)'), isNull);
    expect(dartTooOld('4.0.0'), isNull);
    expect(dartTooOld('2.19.6'), contains('needs Dart 3.11 or later'));
    expect(dartTooOld('unknown'), isNull);
    final code = await create(
      const CreateOptions(name: 'my_notes'),
      directory: directory,
      out: out,
      err: err,
      dartVersion: '3.10.7 (stable)',
    );
    expect(code, exitProblem);
    expect('$err', contains('cadence create: cadence needs Dart 3.11 or later; this is 3.10.7.'));
    expect(directory.listSync(), isEmpty);
  });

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
    Future<Checked<(int, String)>> failing(String _, List<String> arguments) async {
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
