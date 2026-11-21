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
        products: InMemoryProductStore(const [
          Product(id: 'prd_1', name: 'Desk lamp', priceCents: 4500),
          Product(id: 'prd_2', name: 'Floor lamp', priceCents: 12900),
        ]),
      ),
    );
  });

  MkRequest put(String id, Map<String, Object?> data) =>
      MkRequest(HttpMethod.put, '/products/$id', data: data).bearer('local-editor');

  test('GetProduct gives the ETag, and 304 if If-None-Match has it', () async {
    expect(await app.send(MkRequest.get('/products/prd_1')), hasHeader('etag', ['"prd_1.1"']));
    final again = await app.send(MkRequest.get('/products/prd_1').header('if-none-match', '"prd_1.1"'));
    expect(again, hasStatus(304));
  });

  test('UpdateProduct with the current ETag gives 200 and the next ETag', () async {
    final res = await app.send(
      put('prd_1', {'name': 'Desk lamp', 'priceCents': 3900}).header('if-match', '"prd_1.1"'),
    );
    expect(res, allOf(hasStatus(200), hasHeader('etag', ['"prd_1.2"'])));
    expect(res.data, {'id': 'prd_1', 'name': 'Desk lamp', 'priceCents': 3900});
  });

  test('UpdateProduct gives 428 with no If-Match, and 412 with an old ETag', () async {
    final data = {'name': 'Desk lamp', 'priceCents': 3900};
    expect(await app.send(put('prd_1', data)), hasProblem(status: 428));
    await app.send(put('prd_1', data).header('if-match', '"prd_1.1"'));
    expect(await app.send(put('prd_1', data).header('if-match', '"prd_1.1"')), hasProblem(status: 412));
  });

  test('UpdateProduct gives 409 if an other product has the name', () async {
    final res = await app.send(
      put('prd_1', {'name': 'Floor lamp', 'priceCents': 3900}).header('if-match', '"prd_1.1"'),
    );
    expect(res, hasIssue(code: 'shop.product_name_taken'));
  });

  test('DeleteProduct with the current ETag gives 204, and then GetProduct gives 404', () async {
    final res = await app.send(
      MkRequest(HttpMethod.delete, '/products/prd_2').bearer('local-admin').header('if-match', '"prd_2.1"'),
    );
    expect(res, hasStatus(204));
    expect(await app.send(MkRequest.get('/products/prd_2')), hasProblem(status: 404));
  });
}
// #enddocregion test
