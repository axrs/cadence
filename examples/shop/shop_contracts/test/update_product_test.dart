/// Tests the contract and the endpoint of `UpdateProduct` with no server.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('toRequest gives the parts that parse to the same request', () {
    const request = IncomingUpdateProduct(
      productId: 'prd_1',
      name: 'Desk lamp',
      price: IncomingMoney(amount: '24.95', currency: 'EUR'),
      status: .discontinued,
    );
    final parts = IncomingUpdateProduct.contract.toRequest!(request);
    final parsed = IncomingUpdateProduct.contract
        .parse(RequestParts(path: parts.path, body: DecodedBody(parts.body)))
        .valueOrNull!;
    expect(
      (parsed.productId, parsed.name, parsed.description, parsed.status),
      ('prd_1', 'Desk lamp', null, IncomingUpdateStatus.discontinued),
    );
    expect(parsed.price.toData(), {'amount': '24.95', 'currency': 'EUR'});
  });

  test('the status is required, so a client cannot forget to keep a product public', () {
    final result = IncomingUpdateProduct.contract.parse(
      const RequestParts(
        path: {'productId': 'prd_1'},
        body: DecodedBody({
          'name': 'Desk lamp',
          'price': {'amount': '24.95', 'currency': 'EUR'},
        }),
      ),
    );
    expect([for (final issue in result.issuesOrNull!) issue.pointer], ['/body/status']);
  });

  test('updateProduct is PUT /products/:productId, and it requires If-Match and a caller', () {
    expect((updateProduct.method, updateProduct.path), (HttpMethod.put, '/products/:productId'));
    expect(updateProduct.preconditions, Preconditions.ifMatchRequired);
    expect(updateProduct.authentication, Authentication.required);
    expect(updateProduct.access.scopes, {'products:write'});
    expect(updateProduct.issues, {NotFound.info, Gone.info, PreconditionFailed.info, SkuTaken.info, Forbidden.info});
  });
}
