import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/products/get_product.dart' as shop;
import 'package:test/test.dart';

import 'fixtures/converted/get_product.dart' as converted;

void main() {
  test('the converted GetProduct gives the same snapshot as the hand-written GetProduct', () {
    expect(
      converted.IncomingGetProduct.contract.describe().toData(),
      shop.IncomingGetProduct.contract.describe().toData(),
    );
  });

  test('the converted GetProduct reads a request like the hand-written GetProduct', () {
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
}
