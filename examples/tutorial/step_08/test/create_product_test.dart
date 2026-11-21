import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';
import 'package:tutorial_step_08/service/app.dart';
import 'package:tutorial_step_08/service/effects.dart';
import 'package:tutorial_step_08/service/product_store.dart';
import 'package:tutorial_step_08/service/staff.dart';

// #docregion test
void main() {
  late MkApp<ShopDeps> app;

  setUp(() {
    app = MkApp(
      routes: serviceRoutes,
      authenticator: const StaffAuthenticator(),
      effects: EffectHandling(registry: shopEffects),
      dependencies: ShopDeps.fake(
        products: InMemoryProductStore(const [Product(id: 'prd_1', name: 'Desk lamp', priceCents: 4500)]),
      ),
    );
  });

  test('CreateProduct gives 201 with the product and its Location, and GetProduct finds it', () async {
    final res = await app.send(
      MkRequest.post('/products', data: {'name': 'Floor lamp', 'priceCents': 12900}).bearer('local-editor'),
    );
    expect(res, allOf(hasStatus(201), hasHeader('location', ['/products/prd_2'])));
    expect(res.data, {'id': 'prd_2', 'name': 'Floor lamp', 'priceCents': 12900});
    expect(await app.send(MkRequest.get('/products/prd_2')), hasStatus(200));
  });

  test('CreateProduct gives 409 if an other product has the name', () async {
    final res = await app.send(
      MkRequest.post('/products', data: {'name': 'DESK LAMP', 'priceCents': 100}).bearer('local-editor'),
    );
    expect(res, allOf(hasProblem(status: 409), hasIssue(code: 'shop.product_name_taken', pointer: '/body/name')));
  });

  test('CreateProduct gives 422 with an issue for each bad field', () async {
    final res = await app.send(MkRequest.post('/products', data: {'priceCents': -1}).bearer('local-editor'));
    expect(res, hasProblem(status: 422));
    expect(
      res,
      hasOnlyIssues([
        hasIssue(code: 'cadence.required', pointer: '/body/name'),
        hasIssue(code: 'cadence.too_small', pointer: '/body/priceCents'),
      ]),
    );
  });

  test('CreateProduct gives 400 if the body is not JSON', () async {
    final res = await app.send(
      MkRequest.post('/products').bearer('local-editor').header('content-type', 'application/json').raw([123]),
    );
    expect(res, hasProblem(status: 400));
  });
}
// #enddocregion test
