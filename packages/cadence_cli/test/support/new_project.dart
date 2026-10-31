import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:test/test.dart';

/// The packages of this workspace, by name, with their folders. The cadence packages are not on pub.dev.
Map<String, String> workspacePackages() => {
  for (final entity in Directory('..').listSync())
    if (entity is Directory && File('${entity.path}/pubspec.yaml').existsSync())
      entity.uri.pathSegments.where((part) => part.isNotEmpty).lastOrNull ?? entity.path: entity.absolute.path
          .replaceAll(r'\', '/'),
};

/// Whether the tests compile the bootstrap of a Lambda starter. Set `CADENCE_BOOTSTRAP=1` to compile it.
///
/// The showcase also tests a compiled bootstrap. Thus the usual run does not compile it.
bool get compileBootstrap => Platform.environment['CADENCE_BOOTSTRAP'] == '1';

/// Adds the test of a new project of the [runtime], with the [db] and the [infra].
///
/// The test makes the project with `cadence create`, with the packages of this workspace and no network. Then it
/// runs `cadence check`, `dart analyze --fatal-infos` and `dart test`. Each test file has one runtime, so that the
/// files run at the same time. If [more] is not `null`, the test calls it with the folder of the service at the end.
void testNewProject(
  String runtime, {
  String? db,
  String? infra,
  Future<void> Function(String service)? more,
}) {
  test(
    'a new $runtime project${db == null ? '' : ' with --db $db'} passes cadence check and dart test on the first run',
    () async {
      final directory = await Directory.systemTemp.createTemp('cadence_create_');
      addTearDown(() => directory.delete(recursive: true));
      final out = StringBuffer();
      final err = StringBuffer();
      final code = await create(
        CreateOptions(name: 'my_notes', runtime: runtime, db: db, infra: infra),
        directory: directory,
        out: out,
        err: err,
        overrides: workspacePackages(),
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
      expect(analyzed.valueOrNull?.$1, 0, reason: analyzed.valueOrNull?.$2 ?? '');
      final tested = await dartStep(['test'], service.path);
      expect(tested.valueOrNull?.$1, 0, reason: tested.valueOrNull?.$2 ?? '');
      await more?.call(service.path);
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
