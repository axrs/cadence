import 'package:cadence_contract/cadence_contract.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

/// A published product, with the fields that a test does not name.
Product aProduct({
  String id = 'prd_1',
  ProductStatus status = ProductStatus.published,
  List<ProductImage> images = const [],
}) => Product(
  id: ProductId(id),
  sku: const Sku('LAMP-01'),
  name: 'Desk lamp',
  description: null,
  price: const Money.minor(1995, 'EUR'),
  costPrice: const Money.minor(500, 'EUR'),
  supplierId: const SupplierId('4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c'),
  status: status,
  images: images,
  version: 3,
  createdAt: DateTime.utc(2026, 11, 1),
  updatedAt: DateTime.utc(2026, 12, 6, 9, 30),
);

void main() {
  group('Money', () {
    test('toDecimalString gives two decimal places', () {
      expect(
        [
          for (final minor in [1995, 5, 0, 100, -250]) Money.minor(minor, 'EUR').toDecimalString(),
        ],
        ['19.95', '0.05', '0.00', '1.00', '-2.50'],
      );
    });
  });

  group('MemoryProductStore', () {
    test('finds a product that it keeps, and gives null for another id', () async {
      final store = MemoryProductStore([aProduct()]);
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
      final store = MemoryProductStore()
        ..putRow(const ProductId('prd_1'), {...MemoryProductStore.toRow(aProduct()), 'warehouse': 'north'});
      expect((await store.findById(const ProductId('prd_1'))).valueOrNull?.name, 'Desk lamp');
    });

    test('a bad row gives one ContractViolation with all issues of the row as causes', () async {
      final store = MemoryProductStore()
        ..putRow(const ProductId('prd_1'), {
          ...MemoryProductStore.toRow(aProduct()),
          'price_minor': -1,
          'status': 'hidden',
          'updated_at': null,
        });
      final issues = (await store.findById(const ProductId('prd_1'))).issuesOrNull!;
      final violation = issues.single;
      expect(violation.kind, isA<ContractViolation>());
      expect(violation.params, containsPair('direction', 'row'));
      expect(
        [for (final cause in violation.causes!) cause.code],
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

    test('gives the images only if include has images', () {
      final product = aProduct(
        images: const [ProductImage(url: 'https://img.example.com/lamp.jpg', alt: 'A lamp')],
      );
      expect(toOutgoingProduct(product, include: const {ProductInclude.availability}).images, isNull);
      final images = toOutgoingProduct(product, include: const {ProductInclude.images}).images!;
      expect([for (final image in images) (image.url, image.alt)], [('https://img.example.com/lamp.jpg', 'A lamp')]);
    });
  });
}
