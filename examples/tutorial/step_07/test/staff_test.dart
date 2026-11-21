import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';
import 'package:tutorial_step_07/service/app.dart';
import 'package:tutorial_step_07/service/effects.dart';
import 'package:tutorial_step_07/service/product_store.dart';
import 'package:tutorial_step_07/service/staff.dart';

// #docregion test
void main() {
  final app = MkApp(
    routes: serviceRoutes,
    authenticator: const StaffAuthenticator(),
    effects: EffectHandling(registry: shopEffects),
    dependencies: ShopDeps.fake(
      products: InMemoryProductStore(const [Product(id: 'prd_1', name: 'Desk lamp', priceCents: 4500)]),
    ),
  );
  final create = MkRequest.post('/products', data: {'name': 'Floor lamp', 'priceCents': 12900});
  final delete = MkRequest(HttpMethod.delete, '/products/prd_1').header('if-match', '"prd_1.1"');

  test('a caller with no token can read, but gets 401 for a write', () async {
    expect(await app.send(MkRequest.get('/products/prd_1')), hasStatus(200));
    expect(await app.send(create), hasProblem(status: 401));
  });

  test('a token that the authenticator does not know gets 401', () async {
    expect(await app.send(create.bearer('stolen')), hasProblem(status: 401));
  });

  test('an editor can create, but gets 403 for a delete', () async {
    expect(await app.send(create.bearer('local-editor')), hasStatus(201));
    final res = await app.send(delete.bearer('local-editor'));
    expect(res, allOf(hasProblem(status: 403), hasIssue(code: 'cadence.forbidden')));
  });

  test('an admin can delete', () async {
    expect(await app.send(delete.bearer('local-admin')), hasStatus(204));
  });
}
// #enddocregion test
