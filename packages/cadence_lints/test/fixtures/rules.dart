// The fixtures of `rules_must_be_const`.
//
// A comment `expect_lint: <rule>` tells that the rule finds the next line.
import 'package:cadence_contract/cadence_contract.dart';

final class EvenRule extends Schema<int> {
  const EvenRule();

  // expect_lint: rules_must_be_const
  EvenRule.loose();

  factory EvenRule.of() => const EvenRule();

  @override
  Checked<int> check(Object? data, ParseContext context) => const Integer().check(data, context);

  @override
  SchemaDescription describe() => const Integer().describe();
}

// expect_lint: rules_must_be_const
final class NoConstructorRule extends Schema<int> {
  @override
  Checked<int> check(Object? data, ParseContext context) => const Integer().check(data, context);

  @override
  SchemaDescription describe() => const Integer().describe();
}

abstract final class NoteRules {
  static const title = TextRule(maxLength: 9);

  // expect_lint: rules_must_be_const
  static final body = TextRule(maxLength: title.maxLength);

  // expect_lint: rules_must_be_const
  static Schema<int> count = const Integer();

  static final List<String> names = ['title'];

  static const notes = Many(TextRule());
}

const name = TextRule(minLength: 1);

// expect_lint: rules_must_be_const
final code = TextRule(pattern: name.pattern ?? '^a', patternName: 'code');

// The class is not a rule, so its constructor does not need to be const.
final class NoteCounter {
  NoteCounter();

  final Schema<int> rule = const Integer();
}
