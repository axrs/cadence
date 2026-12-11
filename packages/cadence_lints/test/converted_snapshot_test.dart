import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/products/get_product.dart' as shop;
import 'package:test/test.dart';

import 'fixtures/converted/get_product.dart' as converted;

/// The code and the pointer of each issue of [checked], or `null` for a `Pass`.
List<(String, String)>? _issuesOf(Checked<Object?> checked) =>
    checked.issuesOrNull?.map((issue) => (issue.kind.code, issue.at.pointer)).toList();

void main() {
  test('the converted GetProduct gives the same snapshot as the GetProduct of the shop', () {
    expect(
      converted.IncomingGetProduct.contract.describe().toData(),
      shop.IncomingGetProduct.contract.describe().toData(),
    );
  });

  for (final (name, parts) in const [
    ('a product id', RequestParts(path: {'productId': 'prd_1'})),
    (
      'a product id and two includes',
      RequestParts(
        path: {'productId': 'prd_1'},
        query: {
          'include': ['images,availability'],
        },
      ),
    ),
    (
      'an empty id and a repeated or unknown include',
      RequestParts(
        path: {'productId': ''},
        query: {
          'include': ['images,images,other'],
        },
      ),
    ),
  ]) {
    test('the converted GetProduct reads a request with $name like the GetProduct of the shop', () {
      final generated = converted.IncomingGetProduct.contract.parse(parts);
      final written = shop.IncomingGetProduct.contract.parse(parts);
      expect(generated.valueOrNull?.toString(), written.valueOrNull?.toString());
      expect(_issuesOf(generated), _issuesOf(written));
    });
  }

  for (final include in const [
    <shop.ProductInclude>{},
    {shop.ProductInclude.images, shop.ProductInclude.availability},
  ]) {
    test('the generated toRequest with the includes $include gives the parts of the shop', () {
      final names = include.map((value) => value.name).toSet();
      final generated = converted.IncomingGetProduct.contract.toRequest!(
        converted.IncomingGetProduct(
          productId: 'prd_1',
          include: converted.ProductInclude.values.where((value) => names.contains(value.name)).toSet(),
        ),
      );
      final written = shop.IncomingGetProduct.contract.toRequest!(
        shop.IncomingGetProduct(productId: 'prd_1', include: include),
      );
      expect(generated.path, written.path);
      expect(generated.query, written.query);
    });
  }
}
