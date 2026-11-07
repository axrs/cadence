import 'package:cadence_test/cadence_test.dart';
import 'package:cookbook_scheduled_export/app.dart';
import 'package:test/test.dart';

void main() {
  test('the contracts of the recipe agree with the snapshot in test/contracts', () {
    expectAppSnapshots(expectPass(buildExportsApp(toolingRoot())));
  });
}
