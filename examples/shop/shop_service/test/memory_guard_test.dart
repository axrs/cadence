/// Tests `refusalOf`, the check that each store in memory does before each call.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

void main() {
  test('with no work and no guard, the store can continue', () {
    expect(refusalOf(null, null), isNull);
  });

  test('a guard that fails refuses the call with its issues', () {
    // The type `MemoryGuard` names the row, but this guard does not read it.
    // ignore: avoid-unused-parameters
    Checked<void> readOnly({required bool write, String? row}) =>
        write ? Fail(Issues.single(const Conflict(reason: 'read_only'))) : .ok;

    expect(refusalOf(null, readOnly), isNull);
    expect(refusalOf(null, readOnly, write: true)?.issues.first.kind, isA<Conflict>());
  });

  test('the guard gets the write and the row of the call', () {
    final calls = <(bool, String?)>[];
    Checked<void> record({required bool write, String? row}) {
      calls.add((write, row));
      return .ok;
    }

    refusalOf(null, record, write: true, row: 'prd_1');

    expect(calls, [(true, 'prd_1')]);
  });
}
