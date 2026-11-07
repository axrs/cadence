import 'package:cadence_test/cadence_test.dart';
import 'package:cookbook_list_with_cursors/app.dart';
import 'package:test/test.dart';

void main() {
  test('the contracts of the recipe agree with the snapshot in test/contracts', () {
    expectAppSnapshots(expectPass(buildTasksApp(toolingRoot())));
  });
}
