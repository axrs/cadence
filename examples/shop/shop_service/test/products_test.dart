/// Tests the model of a product and `InMemoryProductStore`, with no app.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'support/a_product.dart';

/// A lamp with one image.
final _lampWithImage = aProduct(
  images: const [ProductImage(url: 'https://img.example.com/lamp.jpg', alt: 'A lamp')],
);

void main() {
  group('Money', () {
    for (final (minor, text) in [(1995, '19.95'), (5, '0.05'), (0, '0.00'), (100, '1.00'), (-250, '-2.50')]) {
      test('toDecimalString of $minor minor units is $text', () {
        expect(Money.minor(minor, 'EUR').toDecimalString(), text);
      });
    }
  });

  group('InMemoryProductStore', () {
    test('finds a product that it keeps, and gives null for another id', () async {
      final store = InMemoryProductStore([aProduct()]);
      final found = (await store.findById(const ProductId('prd_1'))).valueOrNull!;
      expect(
        (found.id, found.sku, found.price, found.costPrice),
        (
          const ProductId('prd_1'),
          const Sku('LAMP-01'),
          const Money.minor(1995, 'EUR'),
          const Money.minor(500, 'EUR'),
        ),
      );
      expect(
        (found.status, found.version, found.updatedAt),
        (ProductStatus.published, 3, DateTime.utc(2026, 12, 6, 9, 30)),
      );
      expect(
        await store.findById(const ProductId('prd_2')),
        isA<Pass<Product?>>().having((p) => p.value, 'value', isNull),
      );
    });

    test('a row can have more columns', () async {
      final store = InMemoryProductStore()
        ..putRow(const ProductId('prd_1'), {...InMemoryProductStore.toRow(aProduct()), 'warehouse': 'north'});
      expect((await store.findById(const ProductId('prd_1'))).valueOrNull?.name, 'Desk lamp');
    });

    test('a bad row gives one ContractViolation with all issues of the row as causes', () async {
      final store = InMemoryProductStore()
        ..putRow(const ProductId('prd_1'), {
          ...InMemoryProductStore.toRow(aProduct()),
          'price_minor': -1,
          'status': 'hidden',
          'updated_at': null,
        });
      final issues = (await store.findById(const ProductId('prd_1'))).issuesOrNull!;
      final violation = issues.single;
      expect(violation.kind, isA<ContractViolation>());
      expect(violation.params, containsPair('direction', 'row'));
      expect(
        violation.causes!.map((cause) => cause.code),
        [
          'cadence.too_small',
          'cadence.not_one_of',
          'cadence.null_not_allowed',
        ],
      );
    });
  });

  group('toOutgoingProduct', () {
    test('copies only the public fields', () {
      final outgoing = toOutgoingProduct(aProduct(), include: const {});
      final data = OutgoingProduct.contract.encode(outgoing).valueOrNull! as Map<String, Object?>;
      expect(data.keys, ['id', 'sku', 'name', 'description', 'price', 'images', 'updatedAt']);
      expect(data['price'], {'amount': '19.95', 'currency': 'EUR'});
      expect(data['images'], isNull);
    });

    test('gives no images if include does not have images', () {
      expect(toOutgoingProduct(_lampWithImage, include: const {.availability}).images, isNull);
    });

    test('gives the images if include has images', () {
      final images = toOutgoingProduct(_lampWithImage, include: const {.images}).images!;
      expect(images.map((image) => (image.url, image.alt)), [('https://img.example.com/lamp.jpg', 'A lamp')]);
    });
  });
}
