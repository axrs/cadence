/// The CreateProduct suite, on each database of the shop.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'shop_app.dart';

/// The shop on one database, for [runCreateProductSuite].
abstract interface class ShopUnderTest {
  /// The root of the shop. Each test gets a root with only the seed products.
  ShopRoot get root;

  /// The committed outbox entries, as the type and the status of each entry.
  Future<List<(String, String)>> outbox();

  /// The number of products with the [sku].
  Future<int> productsWithSku(String sku);
}

/// An active supplier.
const _active = '4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c';

/// A supplier that is not active.
const _inactive = '9b8e7d6c-5a4f-4e3d-8c2b-1a0f9e8d7c6b';

/// A supplier that does not exist.
const _unknown = '0d6c2b1a-3e4f-4a5b-8c7d-9e0f1a2b3c4d';

/// A valid image.
const _image = {'url': 'https://cdn.example/mug.webp', 'alt': 'Black mug'};

/// A body that the contract accepts.
Map<String, Object?> _body({
  String sku = 'MUG-BLK-01',
  String status = 'draft',
  String supplierId = _active,
  List<Object?> images = const [],
  String name = 'Black mug',
}) => {
  'sku': sku,
  'name': name,
  'price': {'amount': '19.95', 'currency': 'AUD'},
  'supplierId': supplierId,
  'status': status,
  'images': images,
};

/// A member of the catalog staff who can only read.
const _viewer = StaffUser('usr_viewer', catalogRole: CatalogRole.viewer);

/// A member of the catalog staff who can add drafts, but cannot publish.
const _editor = StaffUser('usr_editor', catalogRole: CatalogRole.editor);

/// Runs the CreateProduct suite on the shop that [build] makes. The suite calls [build] one time for each
/// test.
///
/// The suite sends each request through `buildShopApp`, with the unit of work, the idempotency store and the outbox
/// of the database. Thus it checks what the database keeps, and not only the response.
void runCreateProductSuite(String name, Future<ShopUnderTest> Function() build) {
  group('CreateProduct on $name', () {
    late ShopUnderTest shop;

    setUp(() async => shop = await build());

    Future<MkResponse> send(MkRequest request, {StaffUser as = publisher}) async {
      final app = buildShopApp(
        shop.root,
        auth: staffAuthenticator(as),
        observability: Observability(logs: LogPolicy.json(write: (_) {})),
      ).valueOrNull!;
      final handled = await app.handle(request.toRaw(codecs: app.codecs).valueOrNull!);
      await handled.afterResponse?.call();
      return MkResponse.read(handled, codecs: app.codecs);
    }

    Future<MkResponse> create(Map<String, Object?> body, {StaffUser as = publisher, String? key}) {
      final request = MkRequest.post('/products', data: body);
      return send(key == null ? request : request.idempotencyKey(key), as: as);
    }

    group('permissions', () {
      for (final (user, status, expected) in [
        (_viewer, 'draft', 403),
        (_editor, 'draft', 201),
        (_editor, 'published', 403),
        (publisher, 'published', 201),
      ]) {
        test('${user.catalogRole?.name} making a $status product gives $expected', () async {
          final res = await create(
            _body(status: status, images: [_image]),
            as: user,
          );
          expect(res, hasStatus(expected));
          expect(await shop.productsWithSku('MUG-BLK-01'), expected == 201 ? 1 : 0);
        });
      }

      test('the 403 for a published product points at /body/status, and writes nothing', () async {
        final res = await create(
          _body(status: 'published', images: [_image]),
          as: _editor,
        );
        expect(res.issues, hasOnlyIssues([hasIssue(code: 'cadence.forbidden', pointer: '/body/status')]));
        expect(res, hasNoEffects);
        expect(await shop.outbox(), isEmpty);
      });
    });

    test('201 has Location, ETag and only the public fields, and the outbox has ProductCreated', () async {
      final res = await create(_body());
      expect(res, allOf(hasStatus(201), hasHeader('location', ['/products/prd_3']), hasHeader('etag', ['"prd_3.1"'])));
      expect(res.data, isNot(anyOf(containsPair('supplierId', anything), containsPair('status', anything))));
      expect(res.effects.single, isRecordedEffect<ProductCreated>(status: EffectStatus.delivered));
      expect(await shop.outbox(), [('ProductCreated', 'delivered')]);
    });

    test('every rule failure comes back in one 400, and the 400 wins over the 409', () async {
      final res = await create(_body(sku: 'LAMP-01', status: 'published', supplierId: _unknown));
      expect(res, hasStatus(400));
      expect(
        res.issues,
        hasOnlyIssues([
          hasIssue(code: 'shop.unknown_supplier', pointer: '/body/supplierId'),
          hasIssue(code: 'shop.sku_taken', pointer: '/body/sku'),
          hasIssue(code: 'shop.publish_requires_image', pointer: '/body/images'),
        ]),
      );
      expect(await shop.outbox(), isEmpty);
    });

    test('an inactive supplier gives 409, and writes nothing', () async {
      final res = await create(_body(supplierId: _inactive));
      expect(res, allOf(hasStatus(409), hasIssue(code: 'shop.supplier_inactive', pointer: '/body/supplierId')));
      expect(await shop.productsWithSku('MUG-BLK-01'), 0);
      expect(await shop.outbox(), isEmpty);
    });

    test('two creates of one SKU at the same time give one 201 and one 409, and one event', () async {
      final results = await Future.wait([create(_body()), create(_body())]);
      expect([for (final res in results) res.status]..sort(), [201, 409]);
      expect(results.firstWhere((res) => res.status == 409), hasNoEffects);
      expect(await shop.productsWithSku('MUG-BLK-01'), 1);
      expect(await shop.outbox(), [('ProductCreated', 'delivered')]);
    });

    test('with a key, a retry replays the 201 and adds no event; with no key, a retry is 409', () async {
      const key = '4f9c2a3e-6b1d-4f0e-9d0a-2f5a7c1e8b11';
      final first = await create(_body(), key: key);
      final retry = await create(_body(), key: key);
      expect(retry, allOf(hasStatus(201), hasHeader('idempotent-replayed', ['true']), hasNoEffects));
      expect(retry, hasHeader('location', first.headers.values('location')));
      expect(await shop.outbox(), [('ProductCreated', 'delivered')]);
      final noKey = await create(_body());
      expect(noKey, allOf(hasStatus(409), hasIssue(code: 'shop.sku_taken', pointer: '/body/sku')));
    });

    test('the same key with an other body gives 422, and writes nothing', () async {
      const key = '7a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d';
      expect(await create(_body(), key: key), hasStatus(201));
      final reused = await create(_body(name: 'White mug'), key: key);
      expect(reused, hasStatus(422));
      expect(await shop.productsWithSku('MUG-BLK-01'), 1);
      expect(await shop.outbox(), hasLength(1));
    });
  });
}
