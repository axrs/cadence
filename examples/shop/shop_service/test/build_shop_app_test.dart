/// Tests `buildShopApp` with a local root: the startup checks, the route listing, the OpenAPI document and the
/// transactions.
///
/// The tests use the real app and the database in memory. Two handlers of this file write in a wrong way, to show
/// that the transaction refuses or drops the write.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'support/shop_app.dart';

/// A handler of `GetProduct` that writes a product. A `GET` is read-only, so the write fails.
final class _WriteOnGet extends ActionHandler<IncomingGetProduct> {
  _WriteOnGet(this._products);

  final ProductStore _products;

  @override
  Future<Reply> handle(IncomingGetProduct incoming, RequestContext ctx) async {
    final created = await _products.create(
      const NewProduct(
        sku: Sku('DESK-09'),
        name: 'Desk',
        description: null,
        price: Money.minor(100, 'EUR'),
        supplierId: SupplierId('4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c'),
        status: .published,
      ),
    );
    return switch (created) {
      Pass(:final value) => Reply.ok(OutgoingProduct.contract.of(toOutgoingProduct(value, include: const {}))),
      Fail(:final issues) => Reply.reject(issues),
    };
  }
}

/// A handler of `CreateProduct` that keeps the product, and then fails with `409`.
final class _WriteThenFail extends ActionHandler<IncomingCreateProduct> {
  _WriteThenFail(this._products);

  final ProductStore _products;

  @override
  Future<Reply> handle(IncomingCreateProduct incoming, RequestContext ctx) async {
    await _products.create(toNewProduct(incoming));
    return Reply.fail(SkuTaken(incoming.sku), at: IssuePath.body / 'sku');
  }
}

/// A valid body of `CreateProduct`: a published desk with one image.
const _desk = {
  'sku': 'DESK-01',
  'name': 'Standing desk',
  'price': {'amount': '349.00', 'currency': 'EUR'},
  'supplierId': '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c',
  'status': 'published',
  'images': [
    {'url': 'https://cdn.example/desk.jpg', 'alt': 'The desk'},
  ],
};

/// The app of a local root, with no log output. Each commit waits for [commitDelay].
Future<App<ShopRoot, ShopDeps>> localApp({Duration commitDelay = .zero}) async {
  final root = (await localRoot(commitDelay: commitDelay)).valueOrNull!;
  return buildShopApp(
    root,
    auth: staffAuthenticator(),
    observability: Observability(logs: LogPolicy.json(write: (_) {})),
  ).valueOrNull!;
}

/// Sends the [request] to the [app], and reads the response.
Future<MkResponse> send(App<ShopRoot, ShopDeps> app, MkRequest request) async {
  final handled = await app.handle(request.toRaw(codecs: app.codecs).valueOrNull!);
  return MkResponse.read(handled, codecs: app.codecs);
}

/// Sends a `GET` of [path] to the [app].
Future<MkResponse> get(App<ShopRoot, ShopDeps> app, String path) => send(app, MkRequest.get(path));

void main() {
  test('localRoot and buildShopApp make an app with no startup issues', () async {
    final root = await localRoot();
    final built = root.andThen((root) => buildShopApp(root, auth: staffAuthenticator()));
    expect(built, isPass());
    expect(built.valueOrNull!.warnings, isEmpty);
  });

  test('the route listing has each product endpoint, and only CreateProduct needs a caller', () async {
    final listing = (await localApp()).describe();
    expect(
      [for (final route in listing.anonymous) route.endpoint],
      [
        'GetProduct',
        'UpdateProduct',
        'PatchProduct',
        'DeleteProduct',
        'SearchProducts',
        'ListProducts',
        'ExportProducts',
        'GetOpenApiDocument',
        'GetOpenApiViewer',
        'GetOpenApiViewerScript',
        'GetOpenApiViewerStyles',
      ],
    );
  });

  test('GET /openapi.json gives the document that cadence openapi makes from the same app', () async {
    final app = await localApp();
    final routes = [for (final route in app.describe().routes) route.toData()];
    final expected = openApiDocument(
      contractSnapshotData(app.routes, effects: app.effectRegistry),
      title: 'shop_service',
      version: '1',
      mediaTypes: [for (final codec in app.codecs.codecs) codec.mediaType.essence],
      routes: {for (final route in routes) route['endpoint']! as String: route},
    );
    final response = await get(app, '/openapi.json');
    expect(response, hasStatus(200));
    expect(response.data, expected);
    expect(response.headers.first('etag'), isNotNull);
  });

  test('a seed product is 200, and a bad id is a 400 problem', () async {
    final app = await localApp();
    expect(await get(app, '/products/prd_1'), allOf(hasStatus(200), hasData(containsPair('name', 'Desk lamp'))));
    expect(await get(app, '/products/lamp'), hasIssue(code: 'cadence.invalid_format', pointer: '/path/productId'));
  });

  test('the seed has a draft (404) and a discontinued product (410)', () async {
    final app = await localApp();
    expect(await get(app, '/products/prd_draft'), hasStatus(404));
    expect(await get(app, '/products/prd_old'), hasStatus(410));
    expect(await get(app, '/products/prd_2'), hasData(containsPair('description', isNull)));
  });

  test('a request runs in a transaction, and a commit makes its writes visible to the next request', () async {
    final app = await localApp();
    final created = await send(
      app,
      MkRequest.post('/products', data: _desk),
    );
    expect(created, hasStatus(201));
    expect(created.trace, hasNote('work.options', anything));
    final id = (created.data as Map<String, Object?>)['id'];
    expect(await get(app, '/products/$id'), hasStatus(200));
  });

  test('the idempotency keys are in the database: a retry replays, and a concurrent request gets 409', () async {
    final app = await localApp();
    MkRequest create(String key) => MkRequest.post('/products', data: _desk).idempotencyKey(key);
    const key = '4f9c2a3e-6b1d-4f0e-9d0a-2f5a7c1e8b11';
    final first = await send(app, create(key));
    expect(first, hasStatus(201));
    final retry = await send(app, create(key));
    expect(retry, allOf(hasStatus(201), hasHeader('idempotent-replayed', ['true'])));
    expect(retry.trace, haltedAt(.checkIdempotency));

    const other = '0b6f2d7e-3c4a-4e1b-8f9d-5a6b7c8d9e0f';
    final both = await Future.wait([
      send(app, MkRequest.post('/products', data: {..._desk, 'sku': 'DESK-02'}).idempotencyKey(other)),
      send(app, MkRequest.post('/products', data: {..._desk, 'sku': 'DESK-02'}).idempotencyKey(other)),
    ]);
    expect([for (final res in both) res.status]..sort(), [201, 409]);
    expect(both.firstWhere((res) => res.status == 409), hasIssue(code: 'cadence.idempotency_in_progress'));
  });

  test('a GET is read-only: a write in its handler gives 500, and no change stays', () async {
    final root = (await localRoot()).valueOrNull!;
    final app = App.build<ShopRoot, ShopDeps>(
      routes: [Route<IncomingGetProduct, ShopDeps>.of(getProduct, (deps) => _WriteOnGet(deps.products))],
      root: root,
      work: shopWork,
      unbound: ShopDeps.unbound,
      authenticator: staffAuthenticator(),
      observability: Observability(logs: LogPolicy.json(write: (_) {})),
    ).valueOrNull!;
    final res = await get(app, '/products/prd_1');
    expect(res, hasStatus(500));
    expect(res.trace, hasNote('work.options', containsPair('readOnly', true)));
    final search = await root.database!.products.search(const ProductSearch());
    expect([for (final product in search.valueOrNull!) product.sku.value], isNot(contains('DESK-09')));
  });

  test('two concurrent updates: the engine runs the second again, it gives 412, and one change stays', () async {
    final app = await localApp(commitDelay: const Duration(milliseconds: 50));
    MkRequest rename(String name) => MkRequest(
      HttpMethod.put,
      '/products/prd_1',
      data: {
        'name': name,
        'price': {'amount': '24.95', 'currency': 'EUR'},
        'status': 'published',
      },
    ).ifMatch('"prd_1.1"');
    final both = await Future.wait([send(app, rename('Brass lamp')), send(app, rename('Steel lamp'))]);
    expect([for (final res in both) res.status], [200, 412]);
    expect(both[0].trace, isNot(hasNote('work.retry')));
    expect(both[1].trace, hasNote('work.retry', 1));
    final lamp = await get(app, '/products/prd_1');
    expect(lamp, allOf(hasHeader('etag', ['"prd_1.2"']), hasData(containsPair('name', 'Brass lamp'))));
  });

  test('if the handler fails after a write, the engine rolls back, and no change stays', () async {
    final root = (await localRoot()).valueOrNull!;
    final app = App.build<ShopRoot, ShopDeps>(
      routes: [Route<IncomingCreateProduct, ShopDeps>.of(createProduct, (deps) => _WriteThenFail(deps.products))],
      root: root,
      work: shopWork,
      unbound: ShopDeps.unbound,
      idempotency: IdempotencyKeys(store: (deps) => deps.idempotency),
      authenticator: staffAuthenticator(),
      observability: Observability(logs: LogPolicy.json(write: (_) {})),
    ).valueOrNull!;
    expect(await send(app, MkRequest.post('/products', data: _desk)), hasStatus(409));
    final search = await root.database!.products.search(const ProductSearch());
    expect([for (final product in search.valueOrNull!) product.sku.value], isNot(contains('DESK-01')));
  });
}
