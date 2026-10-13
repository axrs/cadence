import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import '../tool/bundle_templates.dart';

/// The cadence packages of this workspace, by name, with their folders.
Map<String, String> _workspacePackages() => {
  for (final entity in Directory('..').listSync())
    if (entity is Directory && File('${entity.path}/pubspec.yaml').existsSync())
      entity.uri.pathSegments.where((part) => part.isNotEmpty).last: entity.absolute.path.replaceAll(r'\', '/'),
};

Future<ProcessResult> _run(String executable, List<String> arguments, String directory) =>
    Process.run(executable, arguments, workingDirectory: directory, runInShell: Platform.isWindows);

void main() {
  test('the bundle of the shelf template is current. Run tool/bundle_templates.dart to write it again', () {
    expect(
      File(bundlePath).readAsStringSync().replaceAll('\r\n', '\n'),
      bundleTemplate(Directory('template/shelf'), Directory('..')),
    );
  });

  test('renderTemplate fills in the names, and refuses a name that is not snake case', () {
    final files = renderTemplate(shelfTemplate, 'my_notes').valueOrNull!;
    expect(files.keys, containsAll(['.gitignore', 'my_notes_service/lib/build_my_notes_app.dart']));
    expect(files['my_notes_service/lib/build_my_notes_app.dart'], contains('buildMyNotesApp('));
    expect(files['my_notes_service/test/support/my_notes_app.dart'], contains('MkApp<MyNotesDeps> myNotesApp('));
    expect(files.values.join(), isNot(contains('__')));
    for (final name in ['MyNotes', 'my-notes', '1notes', 'notes_', '']) {
      expect(renderTemplate(shelfTemplate, name).issuesOrNull?.single.kind, isA<InvalidFormat>(), reason: name);
    }
  });

  test('a project from the shelf template resolves, formats, has no analysis issue, and its tests pass', () async {
    final root = await Directory.systemTemp.createTemp('cadence_template_');
    addTearDown(() => root.delete(recursive: true));
    final files = renderTemplate(shelfTemplate, 'my_notes', overrides: _workspacePackages()).valueOrNull!;
    for (final MapEntry(key: path, value: text) in files.entries) {
      File('${root.path}/$path')
        ..createSync(recursive: true)
        ..writeAsStringSync(text);
    }
    final dart = Platform.resolvedExecutable;
    final service = '${root.path}/my_notes_service';
    for (final (arguments, directory) in [
      (['pub', 'get', '--offline'], root.path),
      // `cadence create` formats the files after it writes them, because the name changes the length of lines.
      (['format', '.'], root.path),
      (['analyze', '--fatal-infos'], root.path),
      (['test'], service),
    ]) {
      final result = await _run(dart, arguments, directory);
      expect(result.exitCode, 0, reason: 'dart ${arguments.join(' ')}:\n${result.stdout}\n${result.stderr}');
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
