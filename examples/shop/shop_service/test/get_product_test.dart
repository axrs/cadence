/// Tests the route of `GetProduct` with a store in memory: the public contract, the path parameter and the problems.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_cbor/cadence_cbor.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_xml/cadence_xml.dart';
import 'package:shop_contracts/shop_contracts.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'support/a_product.dart';
import 'support/mk_product_store.dart';
import 'support/shop_app.dart';

// The tests for GetProduct, and the parity of JSON, CBOR and XML.
void main() {
  group('GetProduct', () {
    late MkProductStore store;
    late MkApp<ShopDeps> app;

    setUp(() {
      store = MkProductStore();
      app = shopApp(
        routes: const [GetProductHandler.route],
        dependencies: ShopDeps.fake(products: store),
      );
    });

    tearDown(() => expect(store.mk, allAnswersUsed));

    test('200 with the public contract only', () async {
      store.mk.next(MkReply.pass(aProduct()));

      final res = await app.send(MkRequest.get('/products/${aProduct().id.value}').accept('application/json'));

      expect(res, allOf(hasStatus(200), hasContract(OutgoingProduct.contract)));
      expect(res.data, isNot(containsPair('costPrice', anything)));
      expect(res.data, isNot(containsPair('supplierId', anything)));
      expect(store.mk.queries, 1);
    });

    test('the store gets the id of the path', () async {
      store.mk.next(
        MkReply.compute((call) => Pass<Product?>(aProduct(id: (call! as FindProduct).id.value))),
      );
      final res = await app.send(MkRequest.get('/products/prd_42?include=images'));
      expect(res, hasData(allOf(containsPair('id', 'prd_42'), containsPair('images', isEmpty))));
    });

    test('every problem comes back in one 422', () async {
      final res = await app.send(MkRequest.get('/products/nope?include=images,bogus'));

      expect(res, hasStatus(422));
      expect(
        res.issues,
        hasOnlyIssues([
          hasIssue(code: 'cadence.invalid_format', pointer: '/path/productId'),
          hasIssue(code: 'cadence.not_one_of', pointer: '/query/include/1'),
        ]),
      );
      expect(res.trace, haltedAt(.fromContent));
      expect(store.mk.queries, 0);
    });

    test('a draft is a 404, and a discontinued product is a 410', () async {
      store.mk
        ..next(MkReply.pass(aProduct(status: .draft)))
        ..next(MkReply.pass(aProduct(status: .discontinued)));

      expect(await app.send(MkRequest.get('/products/${aProduct().id.value}')), hasStatus(404));
      expect(await app.send(MkRequest.get('/products/${aProduct().id.value}')), hasStatus(410));
    });

    test('a corrupt row is a 500 that hides its details', () async {
      // Strict mode refuses an internal issue, so this test turns it off.
      app = shopApp(
        routes: const [GetProductHandler.route],
        dependencies: ShopDeps.fake(products: store),
        strict: false,
      );
      store.mk.next(
        MkReply.fail(const ContractViolation('products row', direction: .row), source: .store),
      );

      final broken = await app.send(MkRequest.get('/products/${aProduct().id.value}'));
      expect(broken, hasStatus(500));
      expect(broken.issues, hasOnlyIssues([hasIssue(code: 'cadence.internal')]));
    });

    test('a 200 has the ETag of the version and the Last-Modified of the last change', () async {
      store.mk.next(MkReply.pass(aProduct(version: 3)));
      final res = await app.send(MkRequest.get('/products/${aProduct().id.value}'));
      expect(
        res,
        allOf(hasHeader('etag', ['"prd_1.3"']), hasHeader('last-modified', ['Sun, 06 Dec 2026 09:30:00 GMT'])),
      );
    });

    test('304 on a matching If-None-Match', () async {
      store.mk.next(MkReply.pass(aProduct(version: 3)));
      final res = await app.send(
        MkRequest.get('/products/${aProduct().id.value}').header('if-none-match', '"${aProduct().id.value}.3"'),
      );
      expect(res, allOf(hasStatus(304), hasHeader('etag', ['"prd_1.3"'])));
      expect(res.trace, visited([.missing, .hasIfNoneMatch]));
      expect(res.trace, haltedAt(.hasIfNoneMatch));
    });

    test('an old version in If-None-Match gives the 200', () async {
      store.mk.next(MkReply.pass(aProduct(version: 4)));
      final res = await app.send(
        MkRequest.get('/products/${aProduct().id.value}').header('if-none-match', '"prd_1.3"'),
      );
      expect(res, allOf(hasStatus(200), hasHeader('etag', ['"prd_1.4"'])));
    });
  });

  group('GetProduct in each codec', () {
    late MkProductStore store;
    late MkApp<ShopDeps> app;

    setUp(() {
      store = MkProductStore();
      app = shopApp(
        routes: const [GetProductHandler.route],
        dependencies: ShopDeps.fake(products: store),
        codecs: CodecRegistry(const [JsonCodec(), CborCodec(), XmlCodec()], fallback: const JsonCodec()),
      );
    });

    tearDown(() => expect(store.mk, allAnswersUsed));

    /// The Data of the response after a parse with the public contract. Thus a text in JSON, a timestamp in CBOR
    /// and a text in XML give the same Data. XML has texts only, so its Data is parsed with `Coercion.fromText`.
    Object? productData(MkResponse res) => OutgoingProduct.contract
        .parse(
          res.data,
          context: ParseContext(
            coercion: res.contentType?.toString() == 'application/xml' ? .fromText : .strict,
          ),
        )
        .andThen(OutgoingProduct.contract.encode)
        .valueOrNull;

    const problemTypes = {
      'application/json': 'application/problem+json',
      'application/cbor': 'application/problem+cbor',
      'application/xml': 'application/problem+xml',
    };

    forEachCodec(['application/json', 'application/cbor', 'application/xml'], (accept) {
      test('200 with the public contract, in $accept', () async {
        store.mk.next(MkReply.pass(aProduct()));
        final res = await app.send(MkRequest.get('/products/prd_1').accept(accept));
        expect(res, allOf(hasStatus(200), hasHeader('vary', ['Accept'])));
        expect(productData(res), isNotNull);
        expect(res.contentType?.toString(), accept);
        expect(res, hasData(allOf(containsPair('id', 'prd_1'), containsPair('name', 'Desk lamp'))));
      });

      test('a 404 has the same issues, in the problem type of $accept', () async {
        store.mk.next(MkReply.pass(aProduct(status: .draft)));
        final res = await app.send(MkRequest.get('/products/prd_1').accept(accept));
        expect(res, allOf(hasStatus(404), hasIssue(code: 'cadence.not_found')));
        expect(res.contentType?.toString(), problemTypes[accept]);
        // XML gives the status as a text.
        expect(res, hasData(containsPair('status', anyOf(404, '404'))));
      });
    });

    test('JSON, CBOR and XML give the same Data', () async {
      final product = aProduct(
        images: [const ProductImage(url: 'https://cdn.example/lamp.webp', alt: 'Lamp')],
      );
      store.mk
        // The test gives the same value more than one time.
        // ignore: avoid-duplicate-cascades
        ..next(MkReply.pass(product))
        // ignore: avoid-duplicate-cascades
        ..next(MkReply.pass(product))
        // ignore: avoid-duplicate-cascades
        ..next(MkReply.pass(product));
      final json = await app.send(MkRequest.get('/products/prd_1?include=images').accept('application/json'));
      final cbor = await app.send(MkRequest.get('/products/prd_1?include=images').accept('application/cbor'));
      expect(cbor.bytes.length, lessThan(json.bytes.length));
      expect(productData(json), isNotNull);
      final xml = await app.send(MkRequest.get('/products/prd_1?include=images').accept('application/xml'));
      expect(Data.equals(productData(json), productData(cbor)), isTrue);
      expect(Data.equals(productData(json), productData(xml)), isTrue);
    });
  });
}
