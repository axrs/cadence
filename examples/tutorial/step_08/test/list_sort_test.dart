import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';
import 'package:tutorial_step_08/service/app.dart';
import 'package:tutorial_step_08/service/product_store.dart';
import 'package:tutorial_step_08/service/staff.dart';

void main() {
  test('the memory store follows ?sort=-name, also on the next page', () async {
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
    final first = await app.send(MkRequest.get('/catalog').query('limit', '2').query('sort', '-name'));
    expect(names(first), ['Floor lamp', 'Desk lamp']);
    final next = ((first.data! as Map)['page'] as Map)['next']! as String;
    final second = await app.send(
      MkRequest.get('/catalog').query('limit', '2').query('sort', '-name').query('cursor', next),
    );
    expect(names(second), ['Desk chair', 'Bookcase']);
  });
}
