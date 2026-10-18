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

// #docregion chain
/// Gives the address of a local server on the port in [text]. A [Fail] of [parsePort] stops the chain.
Checked<Uri> localServer(String text) =>
    parsePort(text).map((port) => Uri(scheme: 'http', host: 'localhost', port: port));
// #enddocregion chain

// #docregion domain
/// The note is locked, so nobody can change it. Clients get the code `notes.locked`.
final class NoteLocked extends DomainIssue {
  /// Makes the kind for the note [noteId].
  const NoteLocked(this.noteId);

  /// The public description of this kind: its code and its status.
  static const info = IssueInfo<NoteLocked>('notes.locked', status: 409);

  /// The id of the locked note.
  final String noteId;

  @override
  IssueInfo<NoteLocked> get descriptor => info;

  @override
  Map<String, Object?> get params => {'noteId': noteId};
}
// #enddocregion domain

// #docregion every
/// Checks a change of the text of the note [noteId]. The result has each issue, not only the first.
Checked<void> checkEdit(String noteId, {required bool locked, required String text}) => Checked.every([
  if (locked) Fail(Issues.single(NoteLocked(noteId))),
  if (text.isEmpty)
    Fail(Issues.single(const TooSmall(Bound(measure: Measure.length, limit: 1)), at: IssuePath.body / 'text')),
  if (text.length > 280)
    Fail(Issues.single(const TooLarge(Bound(measure: Measure.length, limit: 280)), at: IssuePath.body / 'text')),
]);
// #enddocregion every

// #docregion problem
/// Gives the problem document of the [issues], as the app sends it to a client.
Map<String, Object?> problemOf(Issues issues) => Problem.toData(issues, requestId: 'req_1');
// #enddocregion problem
