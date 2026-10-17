/// The samples of the page about `Checked`.
library;

import 'package:cadence_contract/cadence_contract.dart';

// #docregion parse-port
/// Gives the port in [text], or a `Fail` with each issue. This function does not throw.
Checked<int> parsePort(String text) {
  final port = int.tryParse(text);
  if (port == null) {
    return Fail(Issues.of(Issue(const InvalidFormat(Format.pattern('port')), at: IssuePath.root)));
  }
  if (port > 65535) {
    return Fail(Issues.of(Issue(const TooLarge(Bound(measure: Measure.value, limit: 65535)), at: IssuePath.root)));
  }
  return Pass(port);
}
// #enddocregion parse-port

// #docregion describe
/// Gives a text for the [result] of [parsePort].
String describe(Checked<int> result) => switch (result) {
  Pass(:final value) => 'port $value',
  Fail(:final issues) => 'issues: ${issues.map((issue) => issue.code).join(', ')}',
};
// #enddocregion describe
