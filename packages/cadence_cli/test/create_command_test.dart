import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// The packages of this workspace, by name, with their folders. The cadence packages are not on pub.dev.
Map<String, String> _workspacePackages() => {
  for (final entity in Directory('..').listSync())
    if (entity is Directory && File('${entity.path}/pubspec.yaml').existsSync())
      entity.uri.pathSegments.where((part) => part.isNotEmpty).last: entity.absolute.path.replaceAll(r'\', '/'),
};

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
    expect(CreateOptions.parse(['x'])!.db, isNull);
    for (final arguments in [
      <String>[],
      ['a', 'b'],
      ['a', '--db'],
      ['a', '--runtime'],
      ['a', '--runtime='],
      ['a', '--db='],
      ['a', '--db', 'postgres', '--db', 'postgres'],
    ]) {
      expect(CreateOptions.parse(arguments), isNull, reason: '$arguments');
    }
  });

  test('a wrong name or a runtime with no template gives 64, and writes no file', () async {
    Future<int> run(List<String> arguments) =>
        runCli(['create', ...arguments], directory: directory, out: out, err: err);
    expect(await run(['MyNotes']), exitUsage);
    expect('$err', contains('the name MyNotes is not snake case'));
    expect(await run(['notes', '--runtime', 'lambda']), exitUsage);
    expect(
      '$err',
      contains('no template for the runtime lambda. The templates are: shelf, shelf with --db postgres, dart_frog.'),
    );
    expect(await run(['notes', '--db', 'mysql']), exitUsage);
    expect('$err', contains('no template for the runtime shelf with --db mysql.'));
    expect(await run(['notes', '--color']), exitUsage);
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

  for (final (runtime, db) in [('shelf', null), ('shelf', 'postgres'), ('dart_frog', null)]) {
    test(
      'a new $runtime project${db == null ? '' : ' with --db $db'} passes cadence check and dart test on the first run',
      () async {
        final code = await create(
          CreateOptions(name: 'my_notes', runtime: runtime, db: db),
          directory: directory,
          out: out,
          err: err,
          overrides: _workspacePackages(),
          offline: true,
        );
        expect(code, exitOk, reason: '$err');
        expect('$out', allOf(contains('Ran dart pub get --offline.'), contains('cd my_notes/my_notes_service')));
        final service = Directory('${directory.path}/my_notes/my_notes_service');

        final checkOut = StringBuffer();
        final checkErr = StringBuffer();
        expect(
          await runCli(['check'], directory: service, out: checkOut, err: checkErr),
          exitOk,
          reason: '$checkOut$checkErr',
        );

        final analyzed = await dartStep(['analyze', '--fatal-infos'], '${directory.path}/my_notes');
        expect(analyzed.valueOrNull?.$1, 0, reason: '${analyzed.valueOrNull?.$2}');
        final tested = await dartStep(['test'], service.path);
        expect(tested.valueOrNull?.$1, 0, reason: '${tested.valueOrNull?.$2}');
        if (db != null) expect(File('${service.path}/lib/notes/pg_note_store.dart').existsSync(), isTrue);
        if (runtime == 'dart_frog') {
          expect(File('${service.path}/routes/notes/[noteId].dart').existsSync(), isTrue);
          expect(File('${service.path}/bin/server.dart').existsSync(), isFalse);
        }
      },
      timeout: const Timeout(Duration(minutes: 5)),
    );
  }
}
