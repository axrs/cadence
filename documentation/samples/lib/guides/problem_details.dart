/// The samples of the guide to the problem format.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_treble/cadence_treble.dart';

// #docregion fields
/// Gives the texts that a form shows at each field, from the issues of a [problem].
///
/// The key is the pointer of the issue, for example `/body/title`. The key of an issue with no pointer is the
/// empty text: the issue is about the whole request.
Map<String, List<String>> fieldErrors(ProblemResponse problem) {
  final errors = <String, List<String>>{};
  for (final issue in problem.issues) {
    (errors[issue.pointer ?? ''] ??= []).add(textOf(issue.kind));
  }
  return errors;
}

/// Gives the text for the [kind]. The kind comes from the `code` and the `params`, not from the `message`.
String textOf(IssueKind kind) => switch (kind) {
  TooLarge(:final bound) => 'Use at most ${bound.limit} characters.',
  Required() => 'Fill in this field.',
  RateLimited(:final retryAfter) => 'Try again in ${retryAfter.inSeconds} seconds.',
  UnknownIssue(:final code) => 'The server refused the value ($code).',
  _ => 'The value is not correct.',
};
// #enddocregion fields
