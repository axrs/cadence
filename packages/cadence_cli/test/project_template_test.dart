import 'dart:io';

import 'package:cadence_cli/src/templates/project_template.dart';
import 'package:cadence_cli/src/templates/shelf_template.g.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import '../tool/bundle_templates.dart';

void main() {
  test('the bundle of the shelf template is current. Run tool/bundle_templates.dart to write it again', () {
    expect(
      File(bundlePath).readAsStringSync().replaceAll('\r\n', '\n'),
      bundleTemplate(Directory('template'), Directory('..')),
    );
  });

  group('the CI workflows', () {
    final pinned = RegExp(r'uses: [\w./-]+@[0-9a-f]{40} # v');
    final plain = renderTemplate(shelfTemplate, 'my_notes').valueOrNull!['.github/workflows/ci.yaml']!;
    const commit = '0123456789abcdef0123456789abcdef01234567';
    final checkout = renderTemplate(
      shelfTemplate,
      'my_notes',
      overrides: const {'cadence': '../cadence/packages/cadence'},
      cadenceRef: commit,
    ).valueOrNull!['.github/workflows/ci.yaml']!;

    test('of the published packages read only, keep no token, and fix the version of cadence', () {
      expect(
        plain,
        allOf(
          contains('permissions:\n  contents: read'),
          contains('persist-credentials: false'),
          contains('dart pub global activate cadence_cli $cliVersion'),
        ),
      );
    });

    test('of a checkout read only, keep no token, and check out the commit of cadence', () {
      expect(checkout, allOf(contains('ref: $commit'), contains('permissions:\n  contents: read')));
      expect(RegExp('persist-credentials: false').allMatches(checkout), hasLength(2));
    });

    for (final (name, workflow) in [('the published packages', plain), ('a checkout', checkout)]) {
      test('of $name pin each action', () {
        expect(RegExp('uses: ').allMatches(workflow).length, pinned.allMatches(workflow).length);
      });
    }

    test('of a checkout with no known commit tell you to add the commit', () {
      expect(
        checkoutWorkflow('my_notes', const ['cadence']),
        allOf(contains('# Add the commit of cadence to use'), isNot(matches(RegExp(r'^\s+ref: ', multiLine: true)))),
      );
    });
  });

  test('renderTemplate fills in the names', () {
    final files = renderTemplate(shelfTemplate, 'my_notes').valueOrNull!;
    expect(files.keys, containsAll(['.gitignore', 'my_notes_service/lib/build_my_notes_app.dart']));
    expect(files['my_notes_service/lib/build_my_notes_app.dart'], contains('buildMyNotesApp('));
    expect(files['my_notes_service/test/support/my_notes_app.dart'], contains('MkApp<MyNotesDeps> myNotesApp('));
    expect(files.values.join(), isNot(contains('__')));
  });

  for (final name in ['MyNotes', 'my-notes', '1notes', 'notes_', '']) {
    test('renderTemplate refuses the name "$name", which is not snake case', () {
      expect(renderTemplate(shelfTemplate, name).issuesOrNull?.single.kind, isA<InvalidFormat>());
    });
  }

  test('the namespace of the starter is the name of the project, and cadence.yaml does not give it again', () {
    final files = renderTemplate(shelfTemplate, 'my_notes').valueOrNull!;
    expect(files['my_notes_service/lib/build_my_notes_app.dart'], contains("const serviceNamespace = 'my_notes';"));
    expect(files['my_notes_service/cadence.yaml'], isNot(contains('namespace')));
    expect(files['my_notes_service/test/get_note_test.dart'], contains("hasIssue(code: 'my_notes.invalid_format'"));
  });

  test('the starter turns on cadence_lints with its version, or with the path of an override', () {
    final version = RegExp(
      r'^version: (\S+)',
      multiLine: true,
    ).firstMatch(File('../cadence_lints/pubspec.yaml').readAsStringSync())?.group(1);
    final plain = renderTemplate(shelfTemplate, 'my_notes').valueOrNull!['analysis_options.yaml'];
    expect(plain, contains('plugins:\n  cadence_lints:\n    version: ^$version\n'));
    final local = renderTemplate(
      shelfTemplate,
      'my_notes',
      overrides: {'cadence_lints': '/checkout/packages/cadence_lints'},
    ).valueOrNull!['analysis_options.yaml'];
    expect(local, contains('plugins:\n  cadence_lints:\n    path: /checkout/packages/cadence_lints\n'));
    expect(local, isNot(contains('version:')));
  });
}
