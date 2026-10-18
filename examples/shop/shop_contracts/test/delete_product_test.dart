/// Tests the contract and the endpoint of `DeleteProduct` with no server.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('toRequest gives the path that parses to the same id', () {
    final parts = IncomingDeleteProduct.contract.toRequest!(const IncomingDeleteProduct(productId: 'prd_1'));
    final parsed = IncomingDeleteProduct.contract.parse(RequestParts(path: parts.path)).valueOrNull!;
    expect(parsed.productId, 'prd_1');
  });

  test('deleteProduct is DELETE /products/:productId, and it requires If-Match', () {
    expect((deleteProduct.method, deleteProduct.path), (HttpMethod.delete, '/products/:productId'));
    expect(deleteProduct.preconditions, Preconditions.ifMatchRequired);
    expect(deleteProduct.responses.keys, [204]);
  });
}
