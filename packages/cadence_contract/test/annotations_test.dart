import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

// The annotations must compile on the targets that the generator reads.

@IssueCode('shop.sku_taken', status: 409)
final class SkuTaken {
  const SkuTaken();
}

final class IncomingOrder {
  const IncomingOrder({required this.billing, required this.session});

  @Present()
  final Map<String, Object?>? billing;

  @CookieParam('session')
  final String? session;
}

abstract final class ProductRules {
  static const name = TextRule(trim: true, minLength: 1, maxLength: 200);
}

enum Availability {
  @WireName('in_stock')
  inStock,
  @WireName('sold_out')
  soldOut,
}

enum ProductInclude { reviews, stock }

@IncomingRequest(name: 'IncomingGetProduct')
final class IncomingGetProduct {
  const IncomingGetProduct({required this.productId, required this.include, this.ifNoneMatch});

  @Path('productId')
  final String productId;

  @Query('include', csv: true)
  @Default(<ProductInclude>{})
  final Set<ProductInclude> include;

  @Header('if-none-match')
  final String? ifNoneMatch;
}

@IncomingRequest(name: 'IncomingCreateProduct', body: BodyRule.required)
final class IncomingCreateProduct {
  const IncomingCreateProduct({required this.body});

  @Body()
  final IncomingCreateProductBody body;
}

@IncomingBody(name: 'IncomingCreateProductBody')
@Check(IncomingCreateProductBody.priceIsPositive)
final class IncomingCreateProductBody {
  const IncomingCreateProductBody({required this.name, required this.priceCents, this.apiKey});

  @Rule(ProductRules.name)
  final String name;

  @WireKey('price_cents')
  final int priceCents;

  @Sensitive()
  final String? apiKey;

  static Checked<void> priceIsPositive(IncomingCreateProductBody body) => Checked.ok;
}

@IncomingBody(name: 'IncomingStripeEvent', strict: false)
final class IncomingStripeEvent {
  const IncomingStripeEvent({required this.id});

  final String id;
}

@OutgoingContract(name: 'OutgoingProduct')
final class OutgoingProduct {
  const OutgoingProduct({required this.id, required this.availability, this.subtitle});

  final String id;

  final Availability availability;

  @Since('2026-12')
  final String? subtitle;
}

@RowContract(name: 'ProductRow', table: 'products')
final class ProductRow {
  const ProductRow({required this.id, required this.updatedAt});

  final String id;

  @WireKey('updated_at')
  final DateTime updatedAt;
}

@UnionContract(discriminator: 'type', unknown: IncomingPaymentMethod.other, fallback: UnionFallback.tryEach)
sealed class IncomingPaymentMethod {
  const IncomingPaymentMethod();

  static IncomingPaymentMethod other(String type, Map<String, Object?> data) => OtherPayment(type);
}

@Variant('card')
final class CardPayment extends IncomingPaymentMethod {
  const CardPayment({required this.token});

  @Sensitive()
  final String token;
}

@Variant('invoice')
final class InvoicePayment extends IncomingPaymentMethod {
  const InvoicePayment();
}

final class OtherPayment extends IncomingPaymentMethod {
  const OtherPayment(this.type);

  final String type;
}

IncomingPaymentMethod _keep(String type, Map<String, Object?> data, Issues issues) => OtherPayment(type);

@UnionContract(discriminator: 'kind', onVariantFailure: VariantFailure<IncomingPaymentMethod>.keep(_keep))
sealed class IncomingLenientPayment {}

void main() {
  test('the annotations are const and keep their arguments', () {
    const cookie = CookieParam('session');
    const code = IssueCode('shop.sku_taken', status: 409);
    expect(cookie.name, 'session');
    expect((code.code, code.status), ('shop.sku_taken', 409));
    expect(identical(const Present(), const Present()), isTrue);
  });

  test('annotated declarations compile and work as usual', () {
    const order = IncomingOrder(billing: null, session: 'abc');
    expect((order.billing, order.session), (null, 'abc'));
    expect(const SkuTaken(), isA<SkuTaken>());
  });

  test('the contract annotations are const and keep their arguments', () {
    const request = IncomingRequest(name: 'IncomingGetProduct');
    const body = IncomingBody(name: 'IncomingCreateProductBody');
    const row = RowContract(name: 'ProductRow', table: 'products');
    const union = UnionContract(discriminator: 'type');
    const query = Query('include');
    expect((request.name, request.body), ('IncomingGetProduct', BodyRule.none));
    expect((body.name, body.strict), ('IncomingCreateProductBody', true));
    expect(const OutgoingContract(name: 'OutgoingProduct').name, 'OutgoingProduct');
    expect((row.name, row.table), ('ProductRow', 'products'));
    expect(
      (union.discriminator, union.unknown, union.onVariantFailure, union.fallback),
      (
        'type',
        null,
        null,
        UnionFallback.none,
      ),
    );
    expect((query.name, query.csv), ('include', false));
    expect(const Variant('card').type, 'card');
    expect(
      const Check(IncomingCreateProductBody.priceIsPositive).rule,
      same(IncomingCreateProductBody.priceIsPositive),
    );
    expect(
      (const Path('productId').name, const Header('if-match').name, const WireKey('updated_at').key),
      ('productId', 'if-match', 'updated_at'),
    );
    expect(const Rule(ProductRules.name).rule, same(ProductRules.name));
    expect(const Default(7).value, 7);
    expect((const WireName('in_stock').name, const Since('2026-12').version), ('in_stock', '2026-12'));
    expect(identical(const Body(), const Body()) && identical(const Sensitive(), const Sensitive()), isTrue);
  });

  test('hand-written classes compile with the annotations and without generated mixins', () {
    const product = IncomingGetProduct(productId: 'p_1', include: {ProductInclude.stock});
    const create = IncomingCreateProduct(
      body: IncomingCreateProductBody(name: 'Lamp', priceCents: 1200),
    );
    expect((product.productId, product.ifNoneMatch), ('p_1', null));
    expect(product.include, {ProductInclude.stock});
    expect(IncomingCreateProductBody.priceIsPositive(create.body), isA<Pass<void>>());
    expect(const IncomingStripeEvent(id: 'evt_1').id, 'evt_1');
    expect(const OutgoingProduct(id: 'p_1', availability: Availability.inStock).subtitle, isNull);
    expect(ProductRow(id: 'p_1', updatedAt: DateTime.utc(2026)).updatedAt.year, 2026);
    final other = IncomingPaymentMethod.other('crypto', const {}) as OtherPayment;
    expect(other.type, 'crypto');
    expect(<IncomingPaymentMethod>[const CardPayment(token: 't'), const InvoicePayment()], hasLength(2));
  });
}
