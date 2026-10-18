/// Tests the Data of the event `ProductCreated`, as the outbox keeps it.
library;

import 'package:shop_contracts/shop_contracts.dart';
import 'package:test/test.dart';

void main() {
  const event = ProductCreated(productId: 'prd_3', sku: 'DESK-01', name: 'Desk', status: EventProductStatus.draft);

  test('the event has each key, and parses again to the same event', () {
    final data = ProductCreated.contract.encode(event).valueOrNull;
    expect(data, {'productId': 'prd_3', 'sku': 'DESK-01', 'name': 'Desk', 'status': 'draft'});
    expect(ProductCreated.contract.parse(data).valueOrNull, event);
  });

  test('stored Data with a bad status or no sku does not parse', () {
    final parsed = ProductCreated.contract.parse({'productId': 'prd_3', 'name': 'Desk', 'status': 'gone'});
    expect(parsed.issuesOrNull?.map((issue) => issue.pointer), unorderedEquals(['/body/sku', '/body/status']));
  });
}
