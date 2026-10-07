// Each rule descriptor must have a `const` constructor. A shared contracts package declares its rules as
// `static const`, and a rule that is not `const` stops that.
//
// The list below is a `const` expression. If a constructor is not `const`, this file does not compile, and the
// tests fail. The second test makes sure that the list names each rule class in `lib/src/rules`.
//
// TODO: Remove this test when the `rules_must_be_const` lint replaces it.
@TestOn('vm')
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

enum Size { small, large }

String upper(Size size) => size.name.toUpperCase();
int twice(int value) => value * 2;
bool isEven(int value) => value.isEven;
IssueKind odd(int value) => const InvalidFormat(Format.date);
Schema<int> node() => const Integer();
Checked<int> readCount(ObjectReader f) => f.build(() => 0);

/// One `const` instance of each rule descriptor, with each constructor.
const rules = <String, List<Schema<Object?>>>{
  'TextRule': [
    TextRule(),
    TextRule(minLength: 1, pattern: '^a', patternName: 'a'),
    TextRule.uri(schemes: {'https'}),
  ],
  'Integer': [Integer(), Integer(min: 0, max: 9, multipleOf: 3)],
  'Number': [Number(), Number(min: 0.5)],
  'DecimalRule': [DecimalRule(), DecimalRule(maxScale: 2, min: '0', max: '9.99')],
  'Flag': [Flag()],
  'Timestamp': [Timestamp()],
  'DateOnly': [DateOnly()],
  'Bytes': [Bytes(minLength: 1, maxLength: 9)],
  'Uuid': [Uuid()],
  'Email': [Email()],
  'FileUpload': [
    FileUpload(maxBytes: 9, types: {'image/png'}),
    FileUpload(maxBytes: 9, types: {'image/png'}, image: ImageRule(maxWidth: 9, maxHeight: 9), description: 'a'),
  ],
  'Choice': [Choice(Size.values), Choice<Size>(Size.values, wire: upper)],
  'Many': [Many(Integer(), minItems: 1, maxItems: 9, unique: true, csv: true)],
  'MapOf': [MapOf(TextRule(), key: TextRule(maxLength: 9), maxKeys: 9)],
  'ObjectRule': [ObjectRule(readCount), ObjectRule(readCount, strict: false)],
  'Nullable': [Nullable(Integer())],
  'Mapped': [Mapped<int, int>(Integer(), twice)],
  'Refined': [Refined<int>(Integer(), isEven, odd)],
  'Lazy': [Lazy<int>(node, name: 'node')],
  'Union': [
    Union<Object?>('type', {'count': ObjectRule(readCount)}),
  ],
  'PersonalField': [PersonalField(TextRule())],
  'SensitiveField': [SensitiveField(TextRule())],
  'DeprecatedField': [DeprecatedField(TextRule()), DeprecatedField(Integer(), since: '2026-12', sunset: '2027-06-01')],
};

void main() {
  test('each rule descriptor has a const constructor', () {
    // The file compiles only if each instance in `rules` is const.
    for (final MapEntry(key: name, value: instances) in rules.entries) {
      expect(instances, isNotEmpty, reason: name);
    }
  });

  test('the list names each rule class in lib/src/rules', () {
    final declaration = RegExp(r'^final class (\w+)(<[^{]*>)? extends Schema<', multiLine: true);
    final classes = {
      for (final file in Directory('lib/src/rules').listSync().whereType<File>())
        for (final match in declaration.allMatches(file.readAsStringSync())) match.group(1)!,
    };
    expect(classes, isNotEmpty);
    expect(rules.keys.toSet(), classes, reason: 'Add a const instance of each new rule to `rules`.');
  });
}
