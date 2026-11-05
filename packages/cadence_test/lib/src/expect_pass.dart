/// A test helper that gives the value of a `Pass`.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';

/// Gives the value of [checked] if it is a `Pass`. If it is a `Fail`, the test fails, and the message lists each
/// issue with its code and its pointer.
///
/// Use it in a test for a function that gives a `Checked`, for example `startShelf` or `App.build`:
///
/// ```dart
/// final server = expectPass(await startShelf(buildNotesApp, port: 0));
/// addTearDown(server.close);
/// ```
///
/// The [reason] is added to the message of the failure.
T expectPass<T>(Checked<T> checked, {String? reason}) => switch (checked) {
  Pass(:final value) => value,
  Fail(:final issues) => fail(
    'Expected a Pass${reason == null ? '' : ' ($reason)'}, but the result is a Fail with these issues:\n'
    '${[for (final issue in issues) '  ${issue.code} at ${issue.at.pointer.isEmpty ? '/' : issue.at.pointer}'].join('\n')}',
  ),
};
