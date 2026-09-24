import 'package:cadence_test/cadence_test.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

void main() {
  test('the contracts of the shop agree with the snapshot in test/contracts', () {
    expectContractSnapshots(shopRoutes);
  });
}
