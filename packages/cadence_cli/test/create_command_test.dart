import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/create_command.dart';
import 'package:cadence_cli/src/templates/project_template.dart';
import 'package:cadence_cli/src/templates/shelf_template.g.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/delete_folder.dart';

/// The message for a runtime with no template.
const noTemplate =
    'no template for the runtime vercel. The templates are: shelf, shelf with --db postgres, shelf with --db sqlite, '
    'dart_frog, lambda, server, relic.';

/// Expects that the project in [project] uses the packages of a checkout of cadence, and only the packages that it uses.
void expectCheckoutProject(Directory project) {
  String read(String path) => File('${project.path}/$path').readAsStringSync();
  // The paths of this machine are in pubspec_overrides.yaml, which git ignores, and not in pubspec.yaml.
  expect(read('pubspec.yaml'), isNot(contains('dependency_overrides')));
  final workspace = read('pubspec_overrides.yaml');
  expect(workspace, contains(RegExp(r'cadence_shelf:\n    path: .*/packages/cadence_shelf')));
  expect(read('.gitignore'), contains('pubspec_overrides.yaml'));
  // The CI checks out cadence and writes its own overrides, and the README tells a colleague to do the same.
  expect(
    read('.github/workflows/ci.yaml'),
    allOf(contains('repository: axrs/cadence'), contains('path: ../cadence/packages/%s'), contains('cadence_shelf')),
  );
  expect(read('README.md'), contains('## The packages of cadence'));
  // The project overrides only the packages that it uses.
  expect(workspace, isNot(anyOf(contains('cadence_test_gen:'), contains('cadence_aws:'))));
}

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

  test('parse reads the name and the runtime', () {
    final options = CreateOptions.tryParse(['my_notes', '--runtime', 'shelf'])!;
    expect((options.name, options.runtime), ('my_notes', 'shelf'));
  });

  for (final (arguments, read, value) in [
    (['my_notes'], 'runtime', 'shelf'),
    (['--runtime=lambda', 'x'], 'runtime', 'lambda'),
    (['x', '--db', 'postgres'], 'db', 'postgres'),
    (['x', '--db=postgres'], 'db', 'postgres'),
    (['x', '--db', 'sqlite'], 'db', 'sqlite'),
    (['x'], 'db', null),
    (['x', '--runtime', 'lambda', '--infra', 'cdk'], 'infra', 'cdk'),
    (['x', '--cadence-path', '../cadence'], 'cadencePath', '../cadence'),
    (['x', '--cadence-path=c'], 'cadencePath', 'c'),
    (['x'], 'cadencePath', null),
  ]) {
    test('parse of $arguments gives the $read $value', () {
      final options = CreateOptions.tryParse(arguments)!;
      final values = {
        'runtime': options.runtime,
        'db': options.db,
        'infra': options.infra,
        'cadencePath': options.cadencePath,
      };
      expect(values[read], value);
    });
  }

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
    test('parse refuses $arguments', () {
      expect(CreateOptions.tryParse(arguments), isNull);
    });
  }

  for (final (arguments, message) in [
    (['MyNotes'], 'The name MyNotes is not snake case. Use a name such as my_notes.\n'),
    (['notes', '--runtime', 'vercel'], noTemplate),
    (['notes', '--db', 'mysql'], 'no template for the runtime shelf with --db mysql.'),
    (['notes', '--color'], ''),
  ]) {
    test('create ${arguments.join(' ')} gives 64, and writes no file', () async {
      expect(await runCli(['create', ...arguments], directory: directory, out: out, err: err), exitUsage);
      expect('$err', contains(message));
      expect(directory.listSync(), isEmpty);
    });
  }

  test('a --cadence-path that is not a checkout gives 64, and writes no file', () async {
    final arguments = ['create', 'notes', '--cadence-path', directory.path];
    expect(await runCli(arguments, directory: directory, out: out, err: err), exitUsage);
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
      expectCheckoutProject(Directory('${directory.path}/my_notes'));
      final tested = await dartStep('${directory.path}/my_notes/my_notes_service', ['test']);
      expect(tested.valueOrNull?.$1, 0, reason: '${tested.valueOrNull?.$2}');
    },
    tags: 'e2e',
    timeout: const Timeout(Duration(minutes: 5)),
  );

  group('neededPackages of the shelf template', () {
    final paths = checkoutPackages('../..').valueOrNull!;
    final needed = neededPackages(renderTemplate(shelfTemplate, 'my_notes').valueOrNull!, paths);

    test('keeps the packages that the project names, with their paths', () {
      expect(
        needed.keys,
        containsAll(['cadence', 'cadence_contract', 'cadence_shelf', 'cadence_test', 'cadence_lints']),
      );
      expect(needed['cadence'], paths['cadence']);
    });

    test('keeps the packages of a dependency, and the packages that cadence add can add', () {
      // cadence_shelf needs cadence_io.
      expect(needed.keys, containsAll(['cadence_io', 'cadence_webhooks']));
    });

    test('leaves out the other packages', () {
      expect(needed.keys, isNot(anyOf(contains('cadence_test_gen'), contains('cadence_aws'))));
    });
  });

  for (final (version, matcher) in [
    ('3.10.7 (stable) (Tue Dec 2 2025) on "windows_x64"', contains('this is 3.10.7')),
    ('3.11.0 (stable)', isNull),
    ('3.14.2 (stable)', isNull),
    ('4.0.0', isNull),
    ('2.19.6', contains('needs Dart 3.11 or later')),
    ('unknown', isNull),
  ]) {
    test('dartTooOld of $version', () {
      expect(dartTooOld(version), matcher);
    });
  }

  test('cadence create on a Dart that is too old gives 1 with the versions, and writes no file', () async {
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

  test('a folder that is not empty gives 1', () async {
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
  });

  test('a step that fails gives 1, and the output of the step', () async {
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
