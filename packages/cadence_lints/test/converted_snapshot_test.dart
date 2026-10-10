import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/products/get_product.dart' as shop;
import 'package:test/test.dart';

import 'fixtures/converted/get_product.dart' as converted;

void main() {
  test('the converted GetProduct gives the same snapshot as the GetProduct of the shop', () {
    expect(
      converted.IncomingGetProduct.contract.describe().toData(),
      shop.IncomingGetProduct.contract.describe().toData(),
    );
  });

  test('the converted GetProduct reads a request like the GetProduct of the shop', () {
    for (final parts in const [
      RequestParts(path: {'productId': 'prd_1'}),
      RequestParts(
        path: {'productId': 'prd_1'},
        query: {
          'include': ['images,availability'],
        },
      ),
      RequestParts(
        path: {'productId': ''},
        query: {
          'include': ['images,images,other'],
        },
      ),
    ]) {
      final generated = converted.IncomingGetProduct.contract.parse(parts);
      final written = shop.IncomingGetProduct.contract.parse(parts);
      expect(generated.valueOrNull?.toString(), written.valueOrNull?.toString());
      expect(
        generated.issuesOrNull?.map((issue) => (issue.kind.code, issue.at.pointer)).toList(),
        written.issuesOrNull?.map((issue) => (issue.kind.code, issue.at.pointer)).toList(),
      );
    }
  });

  test('the generated toRequest gives the parts of the toRequest of the shop', () {
    for (final include in const [
      <shop.ProductInclude>{},
      {shop.ProductInclude.images, shop.ProductInclude.availability},
    ]) {
      final names = {for (final value in include) value.name};
      final generated = converted.IncomingGetProduct.contract.toRequest!(
        converted.IncomingGetProduct(
          productId: 'prd_1',
          include: {
            for (final value in converted.ProductInclude.values)
              if (names.contains(value.name)) value,
          },
        ),
      );
      final written = shop.IncomingGetProduct.contract.toRequest!(
        shop.IncomingGetProduct(productId: 'prd_1', include: include),
      );
      expect(generated.path, written.path);
      expect(generated.query, written.query);
    }
  });
}
