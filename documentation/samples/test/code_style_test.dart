import 'package:cadence_doc_samples/contributing/code_style.dart';
import 'package:test/test.dart';

void main() {
  const catalogue = {'sku_1'};

  test('readOrderLine gives the line of a correct request', () {
    final line = readOrderLine(catalogue, {'sku': 'sku_1', 'quantity': 2}).valueOrNull;

    expect((line?.sku, line?.quantity), ('sku_1', 2));
  });

  test('readOrderLine gives cadence.required for a body with no line', () {
    expect(readOrderLine(catalogue, 'text').issuesOrNull?.single.code, 'cadence.required');
  });

  test('readOrderLine gives cadence.not_found for a product that is not in the catalogue', () {
    expect(readOrderLine(catalogue, {'sku': 'sku_2', 'quantity': 2}).issuesOrNull?.single.code, 'cadence.not_found');
  });

  test('readOrderLine gives cadence.too_small for a quantity of 0', () {
    expect(readOrderLine(catalogue, {'sku': 'sku_1', 'quantity': 0}).issuesOrNull?.single.code, 'cadence.too_small');
  });

  test('readOrderLine gives cadence.too_large for a quantity over the maximum', () {
    final result = readOrderLine(catalogue, {'sku': 'sku_1', 'quantity': maxQuantity + 1});

    expect(result.issuesOrNull?.single.code, 'cadence.too_large');
  });

  test('describeStock gives a text for each case of the stock', () {
    expect(describeStock(const InStock(3)), '3 in stock');
    expect(describeStock(const SoldOut()), 'sold out');
  });

  test('lineHeaders has the header etag only if the etag is known', () {
    expect(lineHeaders(const OrderLine('sku_1', 2)), {'content-type': 'application/json', 'x-quantity': '2'});
    expect(lineHeaders(const OrderLine('sku_1', 2), etag: '"v1"')['etag'], '"v1"');
  });
}
