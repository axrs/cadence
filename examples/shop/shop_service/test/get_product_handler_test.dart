/// Tests `GetProductHandler` in an `MkApp` with a `FakeUnitOfWork`, and the list of the routes.
///
/// Read this file first: it shows the simplest test of a handler.
library;

import 'package:cadence_test/cadence_test.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'support/a_product.dart';
import 'support/shop_app.dart';

void main() {
  late FakeUnitOfWork<ShopDeps> work;
  late MkApp<ShopDeps> app;

  setUp(() {
    work = FakeUnitOfWork<ShopDeps>();
    final store = MemoryProductStore([
      aProduct(),
      aProduct(id: 'prd_draft', status: ProductStatus.draft),
      aProduct(id: 'prd_old', status: ProductStatus.discontinued),
    ]);
    app = shopApp(
      dependencies: ShopDeps.fake(products: store),
      work: work,
    );
  });

  test('a published product is 200 with the public fields, in one work that commits', () async {
    final res = await app.send(MkRequest.get('/products/prd_1'));
    expect(res, allOf(hasStatus(200), hasData(containsPair('price', {'amount': '19.95', 'currency': 'EUR'}))));
    expect(res.data, isNot(containsPair('costPrice', anything)));
    expect(work.log, ['begin#1', 'commit#1']);
  });

  test('a missing product and a draft are 404, and a discontinued product is 410', () async {
    expect(await app.send(MkRequest.get('/products/prd_2')), hasIssue(code: 'cadence.not_found'));
    expect(await app.send(MkRequest.get('/products/prd_draft')), hasStatus(404));
    expect(await app.send(MkRequest.get('/products/prd_old')), hasIssue(code: 'cadence.gone'));
    expect(work.log, ['begin#1', 'rollback#1', 'begin#2', 'rollback#2', 'begin#3', 'rollback#3']);
  });

  test('the default dependencies have an empty store', () async {
    expect(await shopApp().send(MkRequest.get('/products/prd_1')), hasStatus(404));
  });

  test('shopRoutes has each product endpoint and CreateRefund', () {
    expect(
      [for (final route in shopRoutes) route.endpoint.name],
      [
        'GetProduct',
        'CreateProduct',
        'UpdateProduct',
        'DeleteProduct',
        'SearchProducts',
        'ListProducts',
        'ExportProducts',
        'CreateRefund',
      ],
    );
  });
}
