import 'dart:io';

import 'package:test/test.dart';

import '../tool/src/style_rules.dart';

const kPath = 'packages/cadence/lib/a.dart';

/// Gives a block body with [lines] lines between the braces.
String block(int lines) => '{\n${List.filled(lines, '  print(1);').join('\n')}\n}';

void main() {
  List<String> found(String source) => [for (final finding in styleFindingsOf(kPath, source)) '$finding'];

  group('the length of a body', () {
    test('a block of 20 lines passes, and a block of 21 lines is a finding', () {
      expect(found('void a() ${block(20)}\n'), isEmpty);
      expect(found('void a() ${block(21)}\n'), ['$kPath:1: a: function-length 21']);
    });

    test('the blank lines and the comments are in the count', () {
      final body = '{\n${List.filled(10, '  // A comment.\n').join()}${List.filled(12, '').join('\n')}}';
      expect(found('void a() $body\n'), ['$kPath:1: a: function-length 21']);
    });

    test('an expression body counts from the line after the arrow to the line of the semicolon', () {
      final lines = List.filled(21, '  1 +').join('\n');
      expect(found('int a() =>\n$lines\n  1;\n'), ['$kPath:1: a: function-length 22']);
      expect(found('int a() => 1;\n'), isEmpty);
    });

    test('a method, a constructor and a local function have a qualified name', () {
      final source =
          'class A {\n  A() ${block(21)}\n  A.named() ${block(21)}\n'
          '  void b() {\n    void c() ${block(21)}\n  }\n}\n';
      expect(found(source).map((each) => each.split(': ')[1]), ['A.new', 'A.named', 'A.b', 'A.b.c']);
    });

    test('a getter, a setter, an extension and an operator have their own names', () {
      final source =
          'extension on int {\n  int get a ${block(21).replaceFirst('{', '{ return 1;')}\n'
          '  set a(int v) ${block(21)}\n  int operator +(int o) ${block(21)}\n}\n';
      expect(found(source).map((each) => each.split(': ')[1]), [
        'extension on int.a',
        'extension on int.a=',
        'extension on int.operator +',
      ]);
    });
  });

  group('the positional parameters', () {
    test('three pass, and four are a finding, with the optional and the field parameters', () {
      expect(found('void a(int b, int c, int d, {int? e}) {}\n'), isEmpty);
      expect(found('void a(int b, int c, int d, [int? e]) {}\n'), ['$kPath:1: a: positional-parameters 4']);
      expect(found('class A {\n  A(this.a, this.b, this.c, this.d);\n  final int a, b, c, d;\n}\n'), [
        '$kPath:2: A.new: positional-parameters 4',
      ]);
    });

    test('a function with the same name as another gets a number', () {
      const source = 'void a() {\n  void b(int c, int d, int e, int f) {}\n  b(1, 2, 3, 4);\n}\n';
      expect(found('$source$source').map((each) => each.split(': ')[1]), ['a.b', 'a@2.b']);
    });
  });

  group('the comparison with the baseline', () {
    final findings = styleFindingsOf(kPath, 'void a(int b, int c, int d, int e) ${block(22)}\nvoid f() ${block(30)}\n');

    test('countStyle gives the value of each rule for each function', () {
      expect(countStyle(findings), {
        kPath: {
          'a': {'function-length': 22, 'positional-parameters': 4},
          'f': {'function-length': 30},
        },
      });
    });

    test('a new function and a larger value are added, and a smaller value passes', () {
      final (:added, :stale, :smaller) = compareStyle({
        kPath: {
          'a': {'function-length': 21, 'positional-parameters': 5},
        },
      }, findings);
      expect(added, [
        '$kPath:1: a: function-length 22 (the baseline has 21)',
        '$kPath:25: f: function-length 30 (the baseline has no entry)',
      ]);
      expect(smaller, ['$kPath:1: a: positional-parameters 4 (the baseline has 5)']);
      expect(stale, isEmpty);
    });

    test('an entry with no finding is stale', () {
      final baseline = {
        ...countStyle(findings),
        'packages/cadence/lib/b.dart': {
          'b': {'function-length': 40},
        },
      };
      final (:added, :stale, smaller: _) = compareStyle(baseline, findings);
      expect(added, isEmpty);
      expect(stale, ['packages/cadence/lib/b.dart: b: function-length (the baseline has 40)']);
    });

    test('readStyleBaseline reads what countStyle gives', () {
      expect(readStyleBaseline(countStyle(findings)), countStyle(findings));
      expect(readStyleBaseline('not a map'), isEmpty);
    });

    test('styleReport gives the count of each rule and of each package', () {
      expect(
        styleReport(findings),
        '1 functions with more than 3 positional parameters\n'
        '2 function bodies of more than 20 lines\n'
        '  cadence: positional-parameters 1, function-length 2\n',
      );
    });
  });

  test('styleFindingsIn reads packages/*/lib and skips the generated files', () {
    final root = Directory.systemTemp.createTempSync('check_style_');
    addTearDown(() => root.deleteSync(recursive: true));
    File('${root.path}/packages/p/lib/a.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync('void a() ${block(21)}\n');
    File('${root.path}/packages/p/lib/a.g.dart').writeAsStringSync('void b() ${block(21)}\n');
    File('${root.path}/packages/p/test/a_test.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync('void c() ${block(21)}\n');
    expect(
      [for (final finding in styleFindingsIn(root)) '$finding'],
      ['packages/p/lib/a.dart:1: a: function-length 21'],
    );
  });
}
