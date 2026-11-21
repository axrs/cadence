/// Tests that the shop follows the conventions of cadence, for example the names of the paths and the problems.
library;

import 'package:cadence_test/cadence_test.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'create_product_test.dart' show aBody;
import 'support/a_product.dart';
import 'support/shop_app.dart';

void main() {
  test('the shop follows the conventions', () async {
    final rows = <String, Map<String, Object?>>{};
    final store = InMemoryProductStore.on(rows)..put(aProduct());
    // The checks put `x` in each parameter of a path. Thus the caller is an owner of the shop `x`, with each scope.
    const owner = StaffUser(
      'usr_owner',
      catalogRole: .publisher,
      memberships: {'x': Membership(shopId: 'x', role: .owner)},
    );
    final app = shopApp(
      dependencies: ShopDeps.fake(products: store),
      authenticator: MkAuthenticator<ShopDeps>.as(owner, scopes: {'products:write', 'refunds:write'}),
    );
    final report = await expectConventions(
      app,
      seeds: ConventionSeeds(
        authenticate: (request) => request,
        idempotent: {
          'CreateProduct': IdempotentSeed(
            request: MkRequest.post('/products', data: aBody()),
            mutated: MkRequest.post('/products', data: aBody({'name': 'Sitting desk'})),
            failing: MkRequest.post('/products', data: aBody({'sku': 'LAMP-01'})),
          ),
        },
        pages: {
          'ListProducts': PageSeed(
            seed: (count) {
              rows.clear();
              for (var n = 0; n <= count; n++) {
                store.put(aListedProduct(n));
              }
            },
            insert: () {
              for (var n = 100; n < 106; n++) {
                store.put(aListedProduct(n));
              }
            },
          ),
        },
      ),
    );
    // Each refund changes the version of its order, so a new key with the same If-Match gives 412. The suite of
    // CreateRefund checks its idempotency (create_refund_suite_test.dart).
    expect(
      report.skipped,
      orderedEquals([
        startsWith('the rate-limit headers'),
        startsWith('expectIdempotent(CreateRefund)'),
      ]),
    );
    expect(report.ran, containsAll(['expectSecureDefaults', 'expectRedacted', 'expectContractSnapshots']));
  });
}
