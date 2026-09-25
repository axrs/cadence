import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

/// The app of a local root, with no log output.
Future<App<ShopRoot, ShopDeps>> localApp() async {
  final root = (await localRoot()).valueOrNull!;
  return buildShopApp(
    root,
    auth: const NoAuthenticator<ShopDeps>(),
    observability: Observability(logs: LogPolicy.json(write: (_) {})),
  ).valueOrNull!;
}

Future<MkResponse> get(App<ShopRoot, ShopDeps> app, String path) async {
  final handled = await app.handle(MkRequest.get(path).toRaw(codecs: app.codecs).valueOrNull!);
  return MkResponse.read(handled, codecs: app.codecs);
}

void main() {
  test('localRoot and buildShopApp make an app with no startup issues', () async {
    final root = await localRoot();
    final built = root.andThen((root) => buildShopApp(root, auth: const NoAuthenticator<ShopDeps>()));
    expect(built, isPass());
    expect(built.valueOrNull!.warnings, isEmpty);
  });

  test('the route listing has each product endpoint, and anonymous callers can call them', () async {
    final listing = (await localApp()).describe();
    expect(
      [for (final route in listing.anonymous) route.endpoint],
      ['GetProduct', 'CreateProduct', 'UpdateProduct', 'DeleteProduct', 'SearchProducts'],
    );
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

  test('a request runs with no transaction, and the trace tells why', () async {
    final res = await get(await localApp(), '/products/prd_1');
    expect(res.trace, hasNote('work.none', 'the stores are in memory and have no transactions'));
  });
}
