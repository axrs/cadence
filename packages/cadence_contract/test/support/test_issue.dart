import 'package:cadence_contract/cadence_contract.dart';

/// A domain kind for tests. Each value has its own [code].
final class TestIssue extends DomainIssue {
  /// Makes a kind with the code [code] and the status [status].
  const TestIssue(this.code, {this.status = 400, this.defaultSource = IssueSource.resource, this.params = const {}});

  static const info = IssueInfo<TestIssue>('test.issue', status: 400);

  @override
  final String code;

  @override
  final int status;

  @override
  final IssueSource defaultSource;

  @override
  final Map<String, Object?> params;

  @override
  IssueInfo<TestIssue> get descriptor => TestIssue.info;
}

/// Makes an issue of a [TestIssue] with the code [code].
Issue issue(String code) => Issue(TestIssue(code));

/// The error in the single [Unexpected] issue of [checked].
Object? causeOf(Checked<Object?> checked) => (checked.issuesOrNull!.single.kind as Unexpected).error;

/// Gives the pointer and the code of each issue of [result], in order.
List<(String?, String)> found(Checked<Object?> result) => [
  for (final issue in result.issuesOrNull!) (issue.pointer, issue.code),
];
