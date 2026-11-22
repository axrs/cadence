import 'dart:io';

import 'package:test/test.dart';

import '../tool/src/ste_rules.dart';

void main() {
  List<SteRule> rules(String source) => [for (final finding in fileFindings('lib/a.dart', source)) finding.rule];

  group('the comments of Dart', () {
    test('a contraction is a finding, and a word in a code span or a quotation is not', () {
      expect(rules("/// It doesn't throw.\nvoid a() {}\n"), [SteRule.contraction]);
      expect(rules("/// It does not throw. See `it's`.\n/// The words \"don't\" are wrong.\n"), isEmpty);
    });

    test('a phrasal verb is a finding at the start of a sentence or after a subject', () {
      expect(rules('/// Turns off all limits.\n'), [SteRule.phrasalVerb]);
      expect(rules('/// Then turn on the TTL.\n'), [SteRule.phrasalVerb]);
      expect(rules('/// The handler could not find out the state.\n'), [SteRule.phrasalVerb]);
      expect(rules('/// The set up of the server.\n/// A lookup of the key.\n'), isEmpty);
    });

    test('"an other" is a finding, and "another" is not', () {
      expect(rules('// Give it to an other relay.\n'), [SteRule.anOther]);
      expect(rules('// Give it to another relay.\n'), isEmpty);
    });

    test('a descriptive sentence over 25 words and an instruction over 20 words are findings', () {
      final description = '/// The ${List.filled(24, 'word').join(' ')} end.\n';
      expect(rules(description), [SteRule.longDescription]);
      final shortDescription = '/// The ${List.filled(23, 'word').join(' ')} end.\n';
      expect(rules(shortDescription), isEmpty);
      final instruction = '/// Give ${List.filled(19, 'word').join(' ')} end.\n';
      expect(rules(instruction), [SteRule.longInstruction]);
      final conditional = '/// If the body is empty, give ${List.filled(16, 'word').join(' ')} end.\n';
      expect(rules(conditional), [SteRule.longInstruction]);
    });

    test('a sentence goes on over lines, and each sentence has the line where it starts', () {
      final source =
          '/// One short sentence.\n/// The ${List.filled(15, 'word').join(' ')}\n'
          '/// ${List.filled(10, 'word').join(' ')} end.\n';
      final findings = fileFindings('lib/a.dart', source);
      expect([for (final finding in findings) (finding.line, finding.rule)], [(2, SteRule.longDescription)]);
    });

    test('a sentence can start with a code span', () {
      final source =
          '/// The ${List.filled(15, 'word').join(' ')} end. `name` is ${List.filled(15, 'word').join(' ')}.\n';
      expect(rules(source), isEmpty);
    });

    test('ignore lines, sample marks, code blocks, URLs and strings with three quotes are skipped', () {
      const source = '''
// ignore: avoid-unsafe-collection-methods, don't
// #docregion turn on
/// ```dart
/// // Don't do it.
/// ```
/// See https://example.com/don't/turn/on.
const text = \'\'\'
// Don't turn on.
\'\'\';
''';
      expect(rules(source), isEmpty);
    });

    test('a comment after code is read, and a // in a string is not a comment', () {
      expect(rules("final a = 1; // Don't change it.\n"), [SteRule.contraction]);
      expect(rules("final url = 'http://example.com/don't';\n"), isEmpty);
    });
  });

  group('the reasons of Because', () {
    test('a reason with no capital or no period is a finding', () {
      expect(rules("final a = Because('the cursor is not signed.');\n"), [SteRule.becauseForm]);
      expect(rules("final a = Because('The cursor is not signed');\n"), [SteRule.becauseForm]);
      expect(
        rules(
          r"final a = Because('$error');"
          '\n',
        ),
        [SteRule.becauseForm],
      );
      expect(rules("final a = Because('The cursor is not signed. Sign it.');\n"), isEmpty);
    });

    test('a name prefix, a value at the start and another reason at the end are allowed', () {
      expect(rules("final a = Because('roots.tooling: give a function.');\n"), isEmpty);
      expect(
        rules(
          r"final a = Because('$file cannot be read.');"
          '\n',
        ),
        isEmpty,
      );
      expect(
        rules(
          r"final a = Because('$name: $reason');"
          '\n',
        ),
        isEmpty,
      );
    });

    test('a reason in two literals is one text, and a reason that is not a literal is skipped', () {
      expect(rules("final a = Because(\n  'The cursor is '\n  'not signed.',\n);\n"), isEmpty);
      expect(rules('final a = Because(reason);\nif (hint case Because(:final reason)) {}\n'), isEmpty);
    });
  });

  test('a YAML comment is read', () {
    expect(
      [for (final f in fileFindings('a.yaml', "# Don't do it.\nkey: value # an other key\n")) f.rule],
      [
        SteRule.contraction,
        SteRule.anOther,
      ],
    );
  });

  test('a generated file gives no findings', () {
    expect(fileFindings('lib/a.g.dart', "/// Don't.\n"), isEmpty);
  });

  test('the report gives the count of each rule and the first findings', () {
    final findings = [for (var i = 1; i <= 3; i++) SteFinding('a.dart', i, SteRule.anOther, 'an other')];
    final report = steReport(findings, first: 2);
    expect(report, contains('"an other": 3'));
    expect(report, contains('a.dart:2: anOther'));
    expect(report, isNot(contains('a.dart:3: anOther')));
    expect(report, contains('and 1 more'));
    expect(steReport(findings, first: null), contains('a.dart:3: anOther'));
  });

  test('the check reads the repository and does not fail', () {
    expect(() => steFindingsIn(Directory('.')), returnsNormally);
  });
}
