import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';

/// The items of the keyset suite in a list, paged by `FakeKeyset`.
final class FakeKeysetUnderTest implements KeysetUnderTest {
  static final _keyset = FakeKeyset<KeysetItem, KeysetSort>(
    sorts: {KeysetSort.createdAt: (i) => i.createdAt.toIso8601String(), KeysetSort.price: (i) => i.price},
    tieBreaker: (i) => i.id,
  );

  @override
  Future<Checked<Page<KeysetItem>>> read(PageRequest<KeysetSort> request) async =>
      Pass(_keyset.page(keysetItems, request));

  @override
  Future<void> close() async {}
}

void main() {
  runKeysetConformance('FakeKeyset', () async => FakeKeysetUnderTest());
}
