/// Tests that the generated `MkProductStore` of `cadence_test_gen` gives the same responses as the hand-written one.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'create_product_test.dart' show aBody;
import 'support/a_product.dart';
import 'support/generated_product_store.dart' as generated;
import 'support/mk_product_store.dart' as hand;
import 'support/shop_app.dart';

/// The parts of a response that a client sees. Strict mode is off, because a test sends a request with no answer.
Future<List<Object?>> seen(ProductStore store, MkRequest request) async {
  final res = await shopApp(deps: ShopDeps.fake(products: store), strict: false).send(request);
  return [res.status, res.data];
}

void main() {
  final get = MkRequest.get('/products/prd_1');
  final post = MkRequest.post('/products', data: aBody());

  for (final (name, answer) in <(String, Checked<Product?>)>[
    ('a product', Pass(aProduct())),
    ('a missing product', const Pass(null)),
    ('a failed store', Fail(Issues.single(const Unavailable()))),
  ]) {
    test('GetProduct: $name gives the same response from both mocks', () async {
      final written = hand.MkProductStore()..mk.next(MkReply.value(answer));
      final made = generated.MkProductStore()..mkProductOrNull.next(MkReply.value(answer));
      expect(await seen(made, get), await seen(written, get));
      expect([written.mk, made], everyElement(allAnswersUsed));
      final call = made.mkProductOrNull.take().valueOrNull! as generated.FindByIdCall;
      expect(call.id, (written.mk.take().valueOrNull! as hand.FindProduct).id);
    });
  }

  test('CreateProduct: a free SKU and a taken SKU give the same responses', () async {
    final created = aProduct(id: 'prd_7');
    final written = hand.MkProductStore();
    written.mk
      ..next(const MkReply.value(Pass<Product?>(null)))
      // The test gives the same value more than one time.
      // ignore: avoid-duplicate-cascades
      ..next(MkReply.value(Pass<Product?>(created)))
      // ignore: avoid-duplicate-cascades
      ..next(MkReply.value(Pass<Product?>(created)));
    final made = generated.MkProductStore();
    made.mkProductIdOrNull
      ..next(const MkReply.value(Pass<ProductId?>(null)))
      ..next(MkReply.value(Pass<ProductId?>(created.id)));
    made.mkProduct.next(MkReply.value(Pass(created)));
    expect(await seen(made, post), await seen(written, post));
    expect(await seen(made, post), await seen(written, post));
    expect([written.mk, made], everyElement(allAnswersUsed));
    final call = made.mkProduct.take().valueOrNull! as generated.CreateCall;
    expect(call.product.sku, (written.mk.takeAll().valueOrNull![1] as hand.CreateProduct).product.sku);
  });

  test('a call with no answer gives the same 500 from both', () async {
    expect(await seen(generated.MkProductStore(), get), await seen(hand.MkProductStore(), get));
  });
}
