/// A check that the rules of a contract agree with its samples.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart' show fail;

import 'arbitrary_invalid.dart';

/// Checks that the rules of [contract] agree with its samples. The check has three parts:
///
/// 1. Each of [runs] correct samples from `contract.samples` parses to a `Pass`.
/// 2. The `toData` of each sample gives Data that the schema parses again, and a second round gives the same Data.
/// 3. The schema refuses each of [runs] wrong samples from `arbitraryInvalid` with exactly the issue at its path.
///
/// The [seed] makes the samples the same on each run. The check does not stop at the first problem. If one or more
/// samples fail, the test fails, and the message gives the seed, each sample and the issues that it gave.
///
/// If the sampler does not know a rule, for example a pattern with no examples, the message gives the path of the
/// rule. Give examples to the rule. For a recursive rule, give the rule of each `Lazy` name in [shapes].
///
/// ```dart
/// test('the rules of IncomingRefund agree with its samples', () => expectRulesAgree(IncomingRefund.contract));
/// ```
void expectRulesAgree<T>(
  Contract<T> contract, {
  int runs = 100,
  int seed = 0,
  ParseContext context = const ParseContext(),
  Map<String, Schema<Object?>> shapes = const {},
}) {
  final problems = rulesAgreeProblems(contract, runs: runs, seed: seed, context: context, shapes: shapes);
  if (problems.isNotEmpty) {
    fail(
      'expectRulesAgree: the rules of ${contract.name} do not agree with ${problems.length} sample(s). '
      'The seed is $seed.\n${problems.map((problem) => '  - $problem').join('\n')}',
    );
  }
}

/// Gives a line for each problem that `expectRulesAgree` finds in [contract]. An empty list means that the rules
/// agree with the samples. This function does not throw, and it does not fail the test.
List<String> rulesAgreeProblems<T>(
  Contract<T> contract, {
  int runs = 100,
  int seed = 0,
  ParseContext context = const ParseContext(),
  Map<String, Schema<Object?>> shapes = const {},
}) {
  switch (contract.schema.samples(count: runs, seed: seed, context: context, shapes: shapes)) {
    case Fail(:final issues):
      return [
        for (final issue in issues) 'no sample at "${issue.at.pointer}": ${issue.kind.params['reason'] ?? issue.code}',
      ];
    case Pass(value: final samples):
      return [
        for (final (index, sample) in samples.indexed) ?_roundTripProblem(contract, context, sample, index: index),
        ...invalidInputProblems(
          contract.schema,
          description: contract.describe(),
          count: runs,
          seed: seed,
          context: context,
          shapes: shapes,
        ),
      ];
  }
}

/// Gives a line if the `toData` of [sample] does not parse again, or if a second round gives other Data.
String? _roundTripProblem<T>(Contract<T> contract, ParseContext context, T sample, {required int index}) {
  switch (contract.encode(sample)) {
    case Fail(:final issues):
      final causes = [for (final issue in issues) ...?issue.causes];
      if (causes.isEmpty) {
        // With no causes, `toData` threw, or it gave a value that is not Data.
        return 'sample $index: toData failed: ${[for (final issue in issues) _describe(issue)].join(', ')}';
      }
      return 'sample $index: toData gave Data that the schema refuses: '
          '${[for (final cause in causes) '${cause.code} at "${cause.at.pointer}"'].join(', ')}';
    case Pass(value: final data):
      return switch (contract.parse(data, context: context).andThen(contract.encode)) {
        Pass(value: final second) when Data.equals(second, data) => null,
        Pass(value: final second) =>
          'sample $index: a second round gave other Data: ${_text(data)} then ${_text(second)}',
        Fail() => 'sample $index: the Data of toData did not parse again: ${_text(data)}',
      };
  }
}

/// The code of [issue], with its parameters, or with the error of an `Unexpected` issue.
String _describe(Issue issue) => switch (issue.kind) {
  Unexpected(:final error) => '${issue.code} ($error)',
  final kind when kind.params.isEmpty => issue.code,
  final kind => '${issue.code} ${kind.params}',
};

/// The JSON text of [data], or its `toString` if it is not JSON, for example bytes.
String _text(Object? data) {
  try {
    return jsonEncode(data);
  } on Object {
    return Error.safeToString(data);
  }
}
