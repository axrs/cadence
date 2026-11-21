import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';
import 'package:tutorial_step_08/service/app.dart';
import 'package:tutorial_step_08/service/product_store.dart';
import 'package:tutorial_step_08/service/staff.dart';

// #docregion test
void main() {
  final app = MkApp(
    routes: serviceRoutes,
    authenticator: const StaffAuthenticator(),
    dependencies: ShopDeps.fake(
      products: InMemoryProductStore(const [
        Product(id: 'prd_1', name: 'Desk lamp', priceCents: 4500),
        Product(id: 'prd_2', name: 'Floor lamp', priceCents: 12900),
        Product(id: 'prd_3', name: 'Desk chair', priceCents: 15900),
        Product(id: 'prd_4', name: 'Bookcase', priceCents: 8900),
      ]),
    ),
  );

  List<Object?> names(MkResponse res) => [
    for (final item in (res.data! as Map)['items'] as List) (item as Map)['name'],
  ];

  String? next(MkResponse res) => ((res.data! as Map)['page'] as Map)['next'] as String?;

  test('ListProducts gives the products by name, two at a time, and the cursor of the next page', () async {
    final first = await app.send(MkRequest.get('/catalog').query('limit', '2'));
    expect(first, allOf(hasStatus(200), hasHeader('link', [contains('rel="next"')])));
    expect(names(first), ['Bookcase', 'Desk chair']);

    final second = await app.send(MkRequest.get('/catalog').query('limit', '2').query('cursor', next(first)!));
    expect(names(second), ['Desk lamp', 'Floor lamp']);
    expect(next(second), isNull);
  });

  test('a cursor that the app did not sign gets 422', () async {
    final res = await app.send(MkRequest.get('/catalog').query('cursor', 'not-a-cursor'));
    expect(res, allOf(hasProblem(status: 422), hasIssue(code: 'cadence.invalid_cursor', pointer: '/query/cursor')));
  });

  test('a limit over 50 gets 422', () async {
    final res = await app.send(MkRequest.get('/catalog').query('limit', '51'));
    expect(res, allOf(hasProblem(status: 422), hasIssue(code: 'cadence.too_large', pointer: '/query/limit')));
  });
}
// #enddocregion test
