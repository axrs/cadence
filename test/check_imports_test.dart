import 'dart:io';

import 'package:test/test.dart';

import '../tool/src/import_rules.dart';

void main() {
  group('checkFile', () {
    List<String> broken(String package, String source) =>
        checkFile(package, 'lib/a.dart', source).map((v) => v.message).toList();

    test('cadence_contract must not import dart:io, dart:html, shelf or another cadence package', () {
      const source = '''
import 'dart:io';
import 'dart:html';
import 'package:shelf/shelf.dart';
import 'package:cadence/cadence.dart';
''';
      expect(broken('cadence_contract', source), hasLength(4));
    });

    test('a package can import itself, relative files and other dart libraries', () {
      const source = '''
import 'dart:async';
import 'package:cadence_contract/src/x.dart';
import 'src/y.dart';
''';
      expect(broken('cadence_contract', source), isEmpty);
    });

    test('cadence must not import dart:io, shelf, dart_frog or an AWS SDK', () {
      const source = '''
import 'dart:io';
import 'package:shelf/shelf.dart';
import 'package:dart_frog/dart_frog.dart';
import 'package:aws_common/aws_common.dart';
''';
      expect(broken('cadence', source), hasLength(4));
    });

    test('only the bridge packages can import treble', () {
      const source = "import 'package:treble/treble.dart';\n";
      expect(broken('cadence_test', source), [
        'cadence_test must not import package:treble/treble.dart (rule: package:treble/)',
      ]);
      expect(broken('cadence_treble', source), isEmpty);
      expect(broken('cadence_treble_test', source), isEmpty);
      expect(broken('shop_service', source), isEmpty);
    });

    test('only cadence_slang can import slang', () {
      const source = "import 'package:slang/slang.dart';\n";
      expect(broken('cadence', source), [
        'cadence must not import package:slang/slang.dart (rule: package:slang/)',
      ]);
      expect(broken('cadence_slang', source), isEmpty);
      expect(broken('shop_service', source), isEmpty);
    });

    test('an app contracts package must not import its service package', () {
      expect(broken('shop_contracts', "import 'package:shop_service/products.dart';\n"), hasLength(1));
    });

    test('export directives and every URI of a conditional import are checked', () {
      const source = '''
export 'package:shelf/shelf.dart';
import 'src/stub.dart'
    if (dart.library.io) 'dart:io'
    if (dart.library.js_interop) 'src/web.dart';
''';
      expect(checkFile('cadence_contract', 'a.dart', source).map((v) => v.line), [1, 2]);
    });

    test('import words inside a declaration are not directives', () {
      const source = "void f() {\n  // import 'dart:io';\n  final s = \"import 'dart:io';\";\n}\n";
      expect(broken('cadence_contract', source), isEmpty);
    });
  });

  group('checkWorkspace', () {
    late Directory root;

    setUp(() => root = Directory.systemTemp.createTempSync('check_imports_'));
    tearDown(() => root.deleteSync(recursive: true));

    void write(String path, String content) => File('${root.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(content);

    test('checks lib and bin of packages and examples, and ignores test', () {
      write('packages/cadence_contract/pubspec.yaml', 'name: cadence_contract\n');
      write('packages/cadence_contract/lib/src/a.dart', "import 'dart:io';\n");
      write('packages/cadence_contract/bin/b.dart', "import 'dart:io';\n");
      write('packages/cadence_contract/test/c_test.dart', "import 'dart:io';\n");
      write('examples/shop/shop_contracts/pubspec.yaml', 'name: shop_contracts\n');
      write('examples/shop/shop_contracts/lib/a.dart', "import 'package:shop_service/s.dart';\n");

      expect(checkWorkspace(root).map((v) => v.file), [
        'examples/shop/shop_contracts/lib/a.dart',
        'packages/cadence_contract/bin/b.dart',
        'packages/cadence_contract/lib/src/a.dart',
      ]);
    });

    test('the command fails and names the broken rule', () async {
      write('packages/cadence/pubspec.yaml', 'name: cadence\n');
      write('packages/cadence/lib/a.dart', "import 'dart:io';\n");

      final result = await Process.run(Platform.resolvedExecutable, ['run', 'tool/check_imports.dart', root.path]);

      expect(result.exitCode, 1);
      expect(result.stderr, contains('packages/cadence/lib/a.dart:1: cadence must not import dart:io (rule: dart:io)'));
    });
  });

  test('the workspace obeys its import rules', () {
    expect(checkWorkspace(Directory.current), isEmpty);
  });
}
