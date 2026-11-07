/// Tests that the contracts and the events of the shop agree with the snapshot in `test/contracts`.
///
/// If a test fails, a contract changed. A change that removes an outgoing field is breaking.
library;

import 'dart:convert';

import 'package:cadence_test/cadence_test.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

void main() {
  test('the contracts and the events of the shop agree with the snapshot in test/contracts', () {
    expectAppSnapshots(expectPass(buildShopApp(toolingRoot(), auth: StaffAuthenticator.local())));
  });

  test('if GetProduct does not send an outgoing field, the change is breaking', () {
    final before = jsonDecode(contractSnapshot(shopRoutes)) as Map<String, Object?>;
    // Make a copy of the snapshot, and remove the field `images` of the product from the copy.
    final after = jsonDecode(contractSnapshot(shopRoutes)) as Map<String, Object?>;
    final product = _at(after, ['GetProduct', 'responses', '200', 'body']);
    (product['children']! as Map).remove('images');
    ((product['constraints']! as Map)['required']! as List).remove('images');

    final diff = ContractDiff.of(before, after);
    expect(diff.isBreaking, isTrue);
    expect(
      [for (final change in diff.breaking) change.pointer],
      [
        '/GetProduct/responses/200/body/constraints/required',
        '/GetProduct/responses/200/body/children/images',
      ],
    );
  });
}

/// Gives the map in [data] at the path of [keys].
Map<String, Object?> _at(Map<String, Object?> data, List<String> keys) =>
    keys.fold(data, (map, key) => map[key]! as Map<String, Object?>);
