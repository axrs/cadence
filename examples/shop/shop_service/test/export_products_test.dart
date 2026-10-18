/// Tests the route of `ExportProducts`. The route has no transaction, so the export reads only the committed rows.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'support/a_product.dart';
import 'support/mk_product_store.dart';
import 'support/shop_app.dart';

/// The app of a local root, with no log output.
Future<(App<ShopRoot, ShopDeps>, ShopRoot)> _localApp() async {
  final root = (await localRoot()).valueOrNull!;
  final app = buildShopApp(
    root,
    auth: staffAuthenticator(),
    observability: Observability(logs: LogPolicy.json(write: (_) {})),
  ).valueOrNull!;
  return (app, root);
}

/// A draft desk that a test adds to the store.
const _desk = NewProduct(
  sku: Sku('DESK-01'),
  name: 'Standing desk',
  description: null,
  price: Money.minor(34900, 'EUR'),
  supplierId: SupplierId('4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c'),
  status: ProductStatus.draft,
);

/// Sends the [request] to the [app], and reads the response.
Future<MkResponse> _send(App<ShopRoot, ShopDeps> app, MkRequest request) async {
  final handled = await app.handle(request.toRaw(codecs: app.codecs).valueOrNull!);
  return MkResponse.read(handled, codecs: app.codecs);
}

void main() {
  test('gives each seed product, also the draft and the discontinued product, with its state', () async {
    final (app, _) = await _localApp();
    final res = await _send(app, MkRequest.get('/exports/products'));
    expect(res, allOf(hasStatus(200), hasContract(OutgoingProductExport.contract)));
    final items = (res.data! as Map<String, Object?>)['items']! as List<Object?>;
    expect(
      [for (final item in items.cast<Map<String, Object?>>()) (item['id'], item['status'])],
      [
        ('prd_1', 'published'),
        ('prd_2', 'published'),
        ('prd_draft', 'draft'),
        ('prd_old', 'discontinued'),
      ],
    );
    expect(items.first, isNot(containsPair('costPrice', anything)));
  });

  test('the route has no work: no transaction for the request, and the export reads only the commits', () async {
    final (app, root) = await _localApp();
    Future<List<Object?>> ids() async {
      final res = await _send(app, MkRequest.get('/exports/products'));
      expect(res.trace, hasNote('work.scope', 'none'));
      expect(res.trace.toData(), isNot(contains('workId')), reason: 'the engine did not begin a work');
      final items = (res.data! as Map<String, Object?>)['items']! as List<Object?>;
      return [for (final item in items.cast<Map<String, Object?>>()) item['id']];
    }

    final work = (await shopWork.begin(root, requestId: 'req_1')).valueOrNull!;
    final created = (await work.dependencies.products.create(_desk)).valueOrNull!;
    expect(await ids(), isNot(contains(created.id.value)), reason: 'the transaction did not commit');
    expect(await work.commit(), isPass());
    expect(await ids(), contains(created.id.value));
  });

  test('a MkApp with the route: the FakeUnitOfWork has no log, and the store gives the products', () async {
    final store = MkProductStore()..mk.next(MkReply.value(Pass(aProduct(id: 'prd_7'))));
    final work = FakeUnitOfWork<ShopDeps>();
    final app = shopApp(
      dependencies: ShopDeps.fake(products: store),
      work: work,
    );
    final res = await app.send(MkRequest.get('/exports/products'));
    expect(res, hasStatus(200));
    expect(work.log, isEmpty);
    expect(store.mk, allAnswersUsed);
  });
}
