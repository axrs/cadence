// Issue kinds with problems. The generator must report each problem. This file is not a fixture of build_runner,
// so no part file is written for it.
import 'package:cadence_contract/cadence_contract.dart';

/// The class does not extend `DomainIssue`.
@IssueCode('shop.plain', status: 409)
final class Plain {
  /// Makes the value.
  const Plain();
}

/// The code has the prefix of the framework, and the status is not a problem status.
@IssueCode('cadence.mine', status: 200)
final class Reserved extends DomainIssue {
  /// Makes the kind.
  const Reserved();

  @override
  IssueInfo<Reserved> get descriptor => const IssueInfo('cadence.mine', status: 200);

  @override
  Map<String, Object?> get params => const {};
}
