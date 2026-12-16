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

  group('checkPubspec', () {
    List<String> broken(String package, String source) =>
        checkPubspec(package, 'pubspec.yaml', source).map((v) => v.message).toList();

    const withTest = '''
name: x
dependencies:
  cadence: ^0.1.0
  cadence_test: ^0.1.0
  cadence_lambda: ^0.1.0

dev_dependencies:
  cadence_test: ^0.1.0
''';

    test('a runtime package must not depend on cadence_test, and a dev dependency is allowed', () {
      expect(broken('cadence_treble', withTest), ['cadence_treble must not depend on cadence_test at runtime']);
      expect(checkPubspec('cadence_treble', 'pubspec.yaml', withTest).single.line, 4);
    });

    test('a test package and an app may depend on cadence_test', () {
      expect(broken('cadence_lambda_test', withTest), isEmpty);
      expect(broken('cadence_treble_test', withTest), isEmpty);
      expect(broken('shop_service', withTest), isEmpty);
    });

    test('cadence_test must not depend on cadence_lambda', () {
      expect(broken('cadence_test', withTest), ['cadence_test must not depend on cadence_lambda at runtime']);
    });

    test('a contracts package depends on no cadence package but cadence_contract, and a dev dependency is allowed', () {
      const contracts = '''
name: shop_contracts
dependencies:
  cadence_contract: ^1.0.0
  cadence_treble: ^1.0.0
  collection: ^1.19.0
  cadence: ^1.0.0

dev_dependencies:
  cadence_contract_gen: ^1.0.0
''';
      expect(broken('shop_contracts', contracts), [
        'shop_contracts must not depend on cadence_treble at runtime',
        'shop_contracts must not depend on cadence at runtime',
      ]);
      expect(broken('shop_client', contracts), isEmpty);
    });
  });

  group('checkWorkspace', () {
    late Directory root;

    setUp(() => root = Directory.systemTemp.createTempSync('check_imports_'));
    tearDown(() => root.deleteSync(recursive: true));

    void write(String path, String content) => File('${root.path}/$path')
      ..createSync(recursive: true)
      ..writeAsStringSync(content);

    test('checks lib and bin of packages and examples, and the runtime dependencies, and ignores test', () {
      write('packages/cadence_contract/pubspec.yaml', 'name: cadence_contract\n');
      write('packages/cadence_contract/lib/src/a.dart', "import 'dart:io';\n");
      write('packages/cadence_contract/bin/b.dart', "import 'dart:io';\n");
      write('packages/cadence_contract/test/c_test.dart', "import 'dart:io';\n");
      write('examples/shop/shop_contracts/pubspec.yaml', 'name: shop_contracts\n');
      write('examples/shop/shop_contracts/lib/a.dart', "import 'package:shop_service/s.dart';\n");
      write('packages/cadence_otel/pubspec.yaml', 'name: cadence_otel\ndependencies:\n  cadence_test: ^0.1.0\n');

      expect(checkWorkspace(root).map((v) => v.file), [
        'examples/shop/shop_contracts/lib/a.dart',
        'packages/cadence_contract/bin/b.dart',
        'packages/cadence_contract/lib/src/a.dart',
        'packages/cadence_otel/pubspec.yaml',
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
