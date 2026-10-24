import 'package:cadence_test/cadence_test.dart';
import 'package:cookbook_webhook_to_job/app.dart';
import 'package:test/test.dart';

void main() {
  test('the contracts of the recipe agree with the snapshot in test/contracts', () {
    expectContractSnapshots(buildPaymentsApp(toolingRoot()).valueOrNull!.routes);
  });
}
