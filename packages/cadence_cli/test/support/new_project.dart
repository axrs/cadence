import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/create_command.dart';
import 'package:test/test.dart';

import 'delete_folder.dart';
import 'test_pub_cache.dart';

/// The packages of this workspace, by name, with their folders. The cadence packages are not on pub.dev.
Map<String, String> workspacePackages() => {
  for (final entity in Directory('..').listSync())
    if (entity is Directory && File('${entity.path}/pubspec.yaml').existsSync()) _folderName(entity): _slashes(entity),
};

String _folderName(Directory folder) => folder.uri.pathSegments.where((part) => part.isNotEmpty).lastOrNull ?? '';

String _slashes(Directory folder) => folder.absolute.path.replaceAll(r'\', '/');

/// Whether the tests compile the bootstrap of a Lambda starter. Set `CADENCE_BOOTSTRAP=1` to compile it.
///
/// The showcase also tests a compiled bootstrap. Thus the usual run does not compile it.
bool get compileBootstrap => Platform.environment['CADENCE_BOOTSTRAP'] == '1';

/// The time limit of a test that makes a project.
const kProjectTimeout = Timeout(Duration(minutes: 5));

/// The name of the test of a new project of the [runtime], with the [db].
String newProjectTest(String runtime, {String? db}) =>
    'a new $runtime project${db == null ? '' : ' with --db $db'} passes cadence check and dart test on the first run';

/// Makes the project `my_notes` in the [directory] with `cadence create`, and gives the folder of its service.
///
/// The project uses the packages of this workspace, and `dart pub get` uses the pub cache of the tests, with no
/// network.
Future<Directory> newProject(Directory directory, {String runtime = 'shelf', String? db, String? infra}) async {
  final out = StringBuffer();
  final err = StringBuffer();
  final code = await create(
    CreateOptions(name: 'my_notes', runtime: runtime, db: db, infra: infra),
    directory: directory,
    out: out,
    err: err,
    overrides: workspacePackages(),
    offline: true,
    step: projectStep,
  );
  expect(code, exitOk, reason: '$err');
  expect('$out', allOf(contains('Ran `dart pub get --offline`.'), contains('cd my_notes/my_notes_service')));
  return Directory('${directory.path}/my_notes/my_notes_service');
}

/// Runs `cadence check` on the [service], `dart analyze --fatal-infos` on its project, and `dart test` on it.
Future<void> expectProjectPasses(Directory service) async {
  final checkOut = StringBuffer();
  final checkErr = StringBuffer();
  expect(
    await runCli(['check'], directory: service, out: checkOut, err: checkErr),
    exitOk,
    reason: '$checkOut$checkErr',
  );
  final analyzed = await projectStep(['analyze', '--fatal-infos'], service.parent.path);
  expect(analyzed.valueOrNull?.$1, 0, reason: analyzed.valueOrNull?.$2 ?? '');
  final tested = await projectStep(['test'], service.path);
  expect(tested.valueOrNull?.$1, 0, reason: tested.valueOrNull?.$2 ?? '');
}

/// Adds the test of a new project of the [runtime], with the [db] and the [infra].
///
/// The test makes the project, and then calls [expectProjectPasses]. Each test file has one runtime, so that the
/// files run at the same time. If [more] is not `null`, the test calls it with the folder of the service at the end.
void testNewProject(
  String runtime, {
  String? db,
  String? infra,
  Future<void> Function(String service)? more,
}) {
  test(newProjectTest(runtime, db: db), () async {
    final directory = await Directory.systemTemp.createTemp('cadence_create_');
    addTearDown(() => deleteFolder(directory));
    final service = await newProject(directory, runtime: runtime, db: db, infra: infra);
    await expectProjectPasses(service);
    await more?.call(service.path);
  }, timeout: kProjectTimeout);
}
