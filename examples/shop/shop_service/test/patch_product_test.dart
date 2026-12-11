/// Tests the route of `PatchProduct` with a store in memory: a JSON merge patch keeps, clears and sets each field.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'support/a_product.dart';
import 'support/shop_app.dart';

void main() {
  late InMemoryProductStore store;
  late MkApp<ShopDeps> app;

  setUp(() {
    store = InMemoryProductStore([
      aProduct(),
      aProduct(id: 'prd_old', status: .discontinued),
    ], () => DateTime.utc(2026, 12, 10, 9));
    app = shopApp(deps: ShopDeps.fake(products: store));
  });

  Future<MkResponse> patch(String id, Map<String, Object?> body, {String type = 'application/merge-patch+json'}) =>
      app.send(MkRequest(HttpMethod.patch, '/products/$id', data: body).contentType(type));

  // The state of the key in the Data of a patch: absent, null or a value.
  String stateOf(Map<String, Object?> data, String key) => switch (data.containsKey(key)) {
    false => 'absent',
    true when data[key] == null => 'null',
    true => 'value',
  };

  Future<Product> stored() async => (await store.findById(const ProductId('prd_1'))).valueOrNull!;

  test('a field that the patch does not name keeps its value', () async {
    final before = await stored();
    final res = await patch('prd_1', {'name': 'Desk lamp, brass'});
    expect(res, allOf(hasStatus(200), hasContract(OutgoingProduct.contract), hasHeader('etag', ['"prd_1.4"'])));
    expect(
      await stored().then((product) => (product.name, product.description, product.price)),
      ('Desk lamp, brass', before.description, before.price),
    );
  });

  test('null clears the description, and a price with its amount and currency sets the price', () async {
    final res = await patch('prd_1', {
      'description': null,
      'price': {'amount': '24.95', 'currency': 'EUR'},
    });
    expect(res, hasStatus(200));
    expect(res.data, containsPair('price', {'amount': '24.95', 'currency': 'EUR'}));
    final after = await stored();
    expect((after.description, after.price), (null, Money.decimal('24.95', 'EUR')));
  });

  test('a partial price gives 422 with the group, and the product does not change', () async {
    final res = await patch('prd_1', {
      'price': {'amount': '24.95'},
    });
    expect(
      res,
      hasOnlyIssues([
        hasIssue(code: 'cadence.inconsistent', pointer: '/body/price/currency'),
      ]),
    );
    expect(res.data, isA<Map<String, Object?>>());
    expect((await stored()).version, 3);
  });

  test('null for the name gives 422, because a product must have a name', () async {
    final res = await patch('prd_1', {'name': null});
    expect(res, hasOnlyIssues([hasIssue(code: 'cadence.null_not_allowed', pointer: '/body/name')]));
  });

  test('application/json is a merge patch too, and another media type is 415', () async {
    expect(await patch('prd_1', {'name': 'Lamp'}, type: 'application/json'), hasStatus(200));
    final text = MkRequest(HttpMethod.patch, '/products/prd_1').raw(utf8.encode('name=Lamp')).contentType('text/plain');
    expect(await app.send(text), hasStatus(415));
  });

  test('a missing product is 404, and a discontinued product is 410', () async {
    expect(await patch('prd_9', {'name': 'Lamp'}), hasStatus(404));
    expect(await patch('prd_old', {'name': 'Lamp'}), hasStatus(410));
  });

  test('the issue of a partial price names the amount and the currency', () {
    const parts = RequestParts(
      path: {'productId': 'prd_1'},
      body: DecodedBody({
        'price': {'currency': 'EUR'},
      }),
    );
    final issue = IncomingPatchProduct.contract.parse(parts).issuesOrNull?.firstOrNull;
    expect(issue?.kind.params, {
      'fields': ['amount', 'currency'],
      'rule': 'together',
    });
    expect(issue?.at.pointer, '/body/price/amount');
  });

  for (final seed in List.generate(30, (seed) => seed)) {
    group('the sample $seed of PatchProduct', () {
      final request = sampleRequest(IncomingPatchProduct.endpoint, seed: seed).valueOrNull!;
      final price = (request.data as Map<String, Object?>?)?['price'] as Map<String, Object?>?;

      test('keeps the price whole', () {
        expect(price == null || stateOf(price, 'amount') == stateOf(price, 'currency'), isTrue, reason: '$price');
      });

      test('gets a documented status', () async {
        expect(const [200, 404], contains((await app.send(request)).status));
      });
    });
  }
}
