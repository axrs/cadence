import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/test_issue.dart';

final class Shipped {}

void main() {
  final kinds = <IssueKind, (String, int, Map<String, Object?>)>{
    const Unexpected('boom'): ('cadence.unexpected', 500, {}),
    const ContractViolation('products row', direction: .row): (
      'cadence.contract_violation',
      500,
      {'contract': 'products row', 'direction': 'row'},
    ),
    const ContractViolation('OutgoingProduct', direction: .outgoing): (
      'cadence.contract_violation',
      500,
      {'contract': 'OutgoingProduct', 'direction': 'outgoing'},
    ),
    const ContractViolation('payments response', direction: .upstream): (
      'cadence.contract_violation',
      502,
      {'contract': 'payments response', 'direction': 'upstream'},
    ),
    const ContractViolation('Shipped', direction: .effect): (
      'cadence.contract_violation',
      500,
      {'contract': 'Shipped', 'direction': 'effect'},
    ),
    const WorkClosed(): ('cadence.work_closed', 500, {}),
    const WorkMismatch(): ('cadence.work_mismatch', 500, {}),
    const UnregisteredEffect(Shipped): ('cadence.unregistered_effect', 500, {'type': 'Shipped'}),
  };

  group('every internal kind', () {
    for (final MapEntry(key: kind, value: (code, status, params)) in kinds.entries) {
      test('$code ${kind.params}', () {
        expect(kind.code, code);
        expect(kind.status, status);
        expect(kind.params, params);
        expect(kind.visibility, Visibility.internal);
        expect(kind.defaultSource, IssueSource.internal);
      });
    }
  });

  test('an internal issue has no pointer', () {
    expect(Issue(const WorkClosed()).pointer, isNull);
  });

  test('a contract violation keeps the issues of the contract as causes', () {
    final causes = Issues.of(issue('cadence.required'));
    final violation = Issue(
      const ContractViolation('products row', direction: .row),
      source: .store,
      causes: causes,
    );
    expect(violation.source, IssueSource.store);
    expect(violation.causes, same(causes));
  });

  test('a switch can match every internal kind', () {
    String describe(IssueKind kind) => switch (kind) {
      Unexpected() => 'unexpected',
      ContractViolation(direction: Direction.upstream) => 'bad upstream',
      ContractViolation() => 'bad contract',
      WorkClosed() || WorkMismatch() => 'bad work',
      UnregisteredEffect() => 'bad effect',
      // An issue has many kinds, and an app adds its own. The other kinds share one answer.
      // ignore: avoid-wildcard-cases-with-sealed-classes
      _ => 'other',
    };
    expect(kinds.keys.map(describe), [
      'unexpected',
      'bad contract',
      'bad contract',
      'bad upstream',
      'bad contract',
      'bad work',
      'bad work',
      'bad effect',
    ]);
  });
}
