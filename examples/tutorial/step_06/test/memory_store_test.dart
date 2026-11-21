import 'package:test/test.dart';
import 'package:tutorial_step_06/service/product_store.dart';

void main() {
  test('a new product does not replace a product of the seed', () async {
    final store = InMemoryProductStore(const [Product(id: 'prd_2', name: 'Desk lamp', priceCents: 4500)]);
    final created = (await store.create(name: 'Floor lamp', priceCents: 12900)).valueOrNull!;
    expect(created.id, 'prd_3');
    expect((await store.findById('prd_2')).valueOrNull?.name, 'Desk lamp');
  });
}
