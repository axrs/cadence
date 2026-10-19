import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';
import 'package:tutorial_step_07/service/app.dart';

void main() {
  test('the contracts of the service agree with the snapshot in test/contracts', () {
    expectContractSnapshots(serviceRoutes);
  });
}
