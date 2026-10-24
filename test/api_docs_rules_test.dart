import 'dart:io';

import 'package:test/test.dart';

import '../tool/src/api_docs_rules.dart';

void main() {
  test('lintProblems finds an analysis_options.yaml without the lint, or with the lint in a comment', () {
    expect(lintProblems('linter:\n  rules:\n    - public_member_api_docs\n'), isEmpty);
    expect(lintProblems('linter:\n  rules:\n    - public_member_api_docs # the API docs\n'), isEmpty);
    expect(lintProblems('linter:\n  rules:\n    # - public_member_api_docs\n'), hasLength(1));
    expect(lintProblems('linter:\n  rules:\n    - comment_references\n'), hasLength(1));
  });

  group('ignoreProblems', () {
    late Directory root;

    setUp(() async => root = await Directory.systemTemp.createTemp('api_docs_'));
    tearDown(() => root.delete(recursive: true));

    test('finds an ignore of the lint in lib, but not in test', () {
      final lib = Directory('${root.path}/packages/a/lib')..createSync(recursive: true);
      File(
        '${lib.path}/a.dart',
      ).writeAsStringSync('/// Docs.\nint a = 1;\n// ignore: public_member_api_docs\nint b = 2;\n');
      File('${lib.path}/b.dart').writeAsStringSync('// ignore_for_file: unused_element, public_member_api_docs\n');
      File('${lib.path}/c.dart').writeAsStringSync('// ignore: unused_element\n');
      final test = Directory('${root.path}/packages/a/test')..createSync(recursive: true);
      File('${test.path}/a_test.dart').writeAsStringSync('// ignore_for_file: public_member_api_docs\n');
      final problems = ignoreProblems(Directory('${root.path}/packages'))..sort();
      expect(problems, [startsWith('packages/a/lib/a.dart:3: '), startsWith('packages/a/lib/b.dart:1: ')]);
    });
  });

  group('dartdocProblems', () {
    test('a clean output has no problems', () {
      expect(dartdocProblems('a', 'Documenting a...\nFound 0 warnings and 0 errors.\n', 0), isEmpty);
    });

    test('each warning gives a problem, with the place in the next line', () {
      const output =
          '  warning: unresolved doc reference [25]\n'
          '    from a: (file:///a/lib/a.dart:1:1)\n'
          '  error: something broke\n'
          'Found 1 warning and 1 error.\n';
      expect(dartdocProblems('a', output, 0), [
        'a: dart doc: warning: unresolved doc reference [25] (from a: (file:///a/lib/a.dart:1:1))',
        'a: dart doc: error: something broke',
      ]);
    });

    test('an output with no summary or an exit code that is not 0 is a problem', () {
      expect(dartdocProblems('a', 'Could not find package', 65), [
        startsWith('a: dart doc did not pass (exit code 65)'),
      ]);
      expect(dartdocProblems('a', 'Found 0 warnings and 0 errors.', 1), hasLength(1));
    });
  });
}
