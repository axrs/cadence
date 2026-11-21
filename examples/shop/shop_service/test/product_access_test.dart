/// Tests the permissions of `UpdateProduct`, `PatchProduct`, `DeleteProduct` and `ExportProducts`.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'support/a_product.dart';
import 'support/shop_app.dart';

const _viewer = StaffUser('usr_viewer', catalogRole: .viewer);
const _editor = StaffUser('usr_editor', catalogRole: .editor);

/// A body of `UpdateProduct` with the [status].
Map<String, Object?> _body(String status) => {
  'name': 'Desk lamp, brass',
  'price': {'amount': '24.95', 'currency': 'EUR'},
  'status': status,
};

void main() {
  late InMemoryProductStore store;

  /// The app with the caller [user], or with no caller if [user] is `null`.
  MkApp<ShopDeps> appAs(StaffUser? user, {Set<String> scopes = const {'products:write'}}) => shopApp(
    dependencies: ShopDeps.fake(products: store),
    authenticator: user == null
        ? MkAuthenticator<ShopDeps>.anonymous()
        : MkAuthenticator<ShopDeps>.as(user, scopes: scopes),
  );

  setUp(() {
    store = InMemoryProductStore([
      aProduct(),
      aProduct(id: 'prd_draft', status: .draft),
    ], () => DateTime.utc(2026, 12, 7, 10));
  });

  MkRequest put(String id, String status, {int version = 3}) =>
      MkRequest(HttpMethod.put, '/products/$id', data: _body(status)).header('if-match', '"$id.$version"');
  MkRequest patch(String id, {int version = 3}) =>
      MkRequest(HttpMethod.patch, '/products/$id', data: {'name': 'Lamp'}).header('if-match', '"$id.$version"');
  MkRequest delete(String id, {int version = 3}) =>
      MkRequest(HttpMethod.delete, '/products/$id').header('if-match', '"$id.$version"');

  test('each change needs a caller with the scope products:write', () async {
    for (final request in [put('prd_1', 'published'), patch('prd_1'), delete('prd_1')]) {
      expect(await appAs(null).send(request), hasStatus(401), reason: '${request.method} with no caller');
      final res = await appAs(_editor, scopes: const {}).send(request);
      expect(res, hasStatus(403), reason: '${request.method} with no scope');
    }
    expect(await appAs(null).send(MkRequest.get('/exports/products')), hasStatus(401));
  });

  test('a viewer cannot change a draft, and the product does not change', () async {
    for (final request in [put('prd_draft', 'draft'), patch('prd_draft'), delete('prd_draft')]) {
      final res = await appAs(_viewer).send(request);
      expect(res, hasIssue(code: 'cadence.forbidden'), reason: '${request.method}');
    }
    expect((await store.findById(const ProductId('prd_draft'))).valueOrNull!.version, 3);
  });

  test('an editor can change and delete a draft', () async {
    expect(await appAs(_editor).send(put('prd_draft', 'draft')), hasStatus(200));
    expect(await appAs(_editor).send(patch('prd_draft', version: 4)), hasStatus(200));
    expect(await appAs(_editor).send(delete('prd_draft', version: 5)), hasStatus(204));
  });

  test('an editor cannot publish a draft: the issue is at the status, with a hint', () async {
    final res = await appAs(_editor).send(put('prd_draft', 'published'));
    expect(res, hasIssue(code: 'cadence.forbidden', pointer: '/body/status'));
    expect((await store.findById(const ProductId('prd_draft'))).valueOrNull!.status, ProductStatus.draft);
  });

  test('an editor cannot change or delete a published product, and a publisher can', () async {
    for (final request in [put('prd_1', 'draft'), patch('prd_1'), delete('prd_1')]) {
      expect(await appAs(_editor).send(request), hasStatus(403), reason: '${request.method}');
    }
    expect((await store.findById(const ProductId('prd_1'))).valueOrNull!.version, 3);
    expect(await appAs(publisher).send(put('prd_1', 'draft')), hasStatus(200));
  });

  test('the export gives the drafts, so it needs products.publish', () async {
    expect(await appAs(_editor).send(MkRequest.get('/exports/products')), hasStatus(403));
    expect(await appAs(publisher).send(MkRequest.get('/exports/products')), hasStatus(200));
  });
}
