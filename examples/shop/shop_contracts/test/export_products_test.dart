/// Tests the contract and the endpoint of `ExportProducts` with no server.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:test/test.dart';

void main() {
  test('the endpoint is GET /exports/products, with no parameters', () {
    expect(
      (exportProducts.method, exportProducts.path, exportProducts.name),
      (
        HttpMethod.get,
        '/exports/products',
        'ExportProducts',
      ),
    );
    expect(IncomingExportProducts.contract.parse(const RequestParts()).valueOrNull, const IncomingExportProducts());
  });

  test('an export keeps the state and the version of each product, in a round trip', () {
    final export = OutgoingProductExport(
      items: [
        OutgoingExportedProduct(
          id: 'prd_draft',
          sku: 'SOFA-01',
          name: 'Sofa',
          status: OutgoingProductStatus.draft,
          price: const OutgoingMoney(amount: '899.00', currency: 'EUR'),
          version: 3,
          updatedAt: DateTime.utc(2026, 12, 1),
        ),
      ],
    );
    final data = OutgoingProductExport.contract.toData(export);
    expect(
      ((data! as Map)['items'] as List).single,
      allOf(containsPair('status', 'draft'), containsPair('version', 3)),
    );
    final back = OutgoingProductExport.contract.schema.parse(data).valueOrNull!;
    expect((back.items.single.status, back.items.single.version), (OutgoingProductStatus.draft, 3));
  });

  test('a state that is not known is a NotOneOf issue', () {
    final result = OutgoingExportedProduct.contract.schema.parse({
      'id': 'prd_1',
      'sku': 'LAMP-01',
      'name': 'Lamp',
      'status': 'sold',
      'price': {'amount': '1.00', 'currency': 'EUR'},
      'version': 1,
      'updatedAt': '2026-12-01T00:00:00.000Z',
    });
    expect(
      [for (final issue in result.issuesOrNull!) (issue.code, issue.pointer)],
      [
        ('cadence.not_one_of', '/body/status'),
      ],
    );
  });
}
