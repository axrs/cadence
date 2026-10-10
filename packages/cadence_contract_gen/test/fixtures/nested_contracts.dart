// Annotated classes that contain other contract classes and unions. The file `nested_contracts.g.dart` is the output
// of build_runner. Run `dart run build_runner build` in this package to write it again.
import 'package:cadence_contract/cadence_contract.dart';

part 'nested_contracts.g.dart';

/// An address in a body.
@IncomingBody(name: 'IncomingAddress')
final class IncomingAddress with _$IncomingAddressMembers {
  /// Makes the address.
  const IncomingAddress({required this.line1, required this.postcode});

  /// The contract.
  static const contract = _$IncomingAddressContract;

  /// The first line.
  @Rule(TextRule(minLength: 1, maxLength: 100))
  final String line1;

  /// The postcode, or `null`.
  final String? postcode;
}

/// A line of an order.
@IncomingBody(name: 'IncomingOrderLine')
final class IncomingOrderLine with _$IncomingOrderLineMembers {
  /// Makes the line.
  const IncomingOrderLine({required this.sku, required this.quantity});

  /// The contract.
  static const contract = _$IncomingOrderLineContract;

  /// The stock keeping unit.
  final String sku;

  /// The quantity.
  @Rule(Integer(min: 1))
  final int quantity;
}

/// How the customer pays. The field `type` tells the variant. An unknown type becomes an [OtherPayment].
@UnionContract(discriminator: 'type', unknown: IncomingPaymentMethod.other)
sealed class IncomingPaymentMethod {
  const IncomingPaymentMethod();

  /// The contract.
  static const contract = _$IncomingPaymentMethodContract;

  /// Makes the value for an unknown type.
  static IncomingPaymentMethod other(String type, Map<String, Object?> data) => OtherPayment(type, data);
}

/// A payment by card.
@Variant('card')
final class CardPayment extends IncomingPaymentMethod with _$CardPaymentMembers {
  /// Makes the payment.
  const CardPayment({required this.token, required this.last4});

  /// The token of the card.
  @Sensitive()
  final String token;

  /// The last four digits, or `null`.
  final String? last4;
}

/// A payment by invoice. It has no field.
@Variant('invoice')
final class InvoicePayment extends IncomingPaymentMethod with _$InvoicePaymentMembers {
  /// Makes the payment.
  const InvoicePayment();
}

/// A payment of a type that the app does not know.
final class OtherPayment extends IncomingPaymentMethod {
  /// Makes the payment.
  const OtherPayment(this.type, this.data);

  /// The type.
  final String type;

  /// The other keys.
  final Map<String, Object?> data;

  /// Gives the Data of the payment.
  Map<String, Object?> toData() => {'type': type, ...data};
}

/// A shape. A known shape that does not parse becomes a [BrokenShape], and an object with no `kind` tries each shape.
@UnionContract(
  discriminator: 'kind',
  onVariantFailure: VariantFailure.keep(IncomingShape.broken),
  fallback: UnionFallback.tryEach,
)
sealed class IncomingShape {
  const IncomingShape();

  /// The contract.
  static const contract = _$IncomingShapeContract;

  /// Makes the value for a known shape that does not parse.
  static IncomingShape broken(String kind, Map<String, Object?> data, Issues issues) => BrokenShape(kind);

  /// Gives the Data of the shape.
  Map<String, Object?> toData();
}

/// A circle.
@Variant('circle')
final class Circle extends IncomingShape {
  /// Makes the circle.
  const Circle({required this.radius});

  /// The radius.
  @Rule(Number(min: 0))
  final double radius;

  @override
  Map<String, Object?> toData() => {'kind': 'circle', 'radius': radius};
}

/// A shape that did not parse.
final class BrokenShape extends IncomingShape {
  /// Makes the shape.
  const BrokenShape(this.kind);

  /// The kind.
  final String kind;

  @override
  Map<String, Object?> toData() => {'kind': kind};
}

/// An order, with nested objects, a list of objects, a union and a map of unions.
@IncomingBody(name: 'IncomingCreateOrder')
final class IncomingCreateOrder with _$IncomingCreateOrderMembers {
  /// Makes the order.
  const IncomingCreateOrder({
    required this.shipping,
    required this.billing,
    required this.lines,
    required this.payment,
    required this.shapes,
  });

  /// The contract.
  static const contract = _$IncomingCreateOrderContract;

  /// The address for the delivery.
  final IncomingAddress shipping;

  /// The address for the invoice. An explicit `null` means the same as [shipping].
  @Present()
  final IncomingAddress? billing;

  /// The lines.
  final List<IncomingOrderLine> lines;

  /// The payment.
  final IncomingPaymentMethod payment;

  /// The shapes, by name, or `null`.
  final Map<String, IncomingShape>? shapes;
}

/// A line of a receipt.
@OutgoingContract(name: 'OutgoingReceiptLine')
final class OutgoingReceiptLine {
  /// Makes the line.
  const OutgoingReceiptLine({required this.sku});

  /// The contract.
  static const contract = _$OutgoingReceiptLineContract;

  /// The stock keeping unit.
  final String sku;
}

/// A receipt in a response.
@OutgoingContract(name: 'OutgoingReceipt')
final class OutgoingReceipt {
  /// Makes the receipt.
  const OutgoingReceipt({required this.lines, required this.payment});

  /// The contract.
  static const contract = _$OutgoingReceiptContract;

  /// The lines.
  final List<OutgoingReceiptLine> lines;

  /// The payment, or `null`.
  final IncomingPaymentMethod? payment;
}

/// A request whose body is a nested contract.
@IncomingRequest(name: 'IncomingCreateOrderRequest', body: BodyRule.required)
final class IncomingCreateOrderRequest {
  /// Makes the request.
  const IncomingCreateOrderRequest({required this.shopId, required this.body});

  /// The contract.
  static const contract = _$IncomingCreateOrderRequestContract;

  /// The shop.
  @Path('shopId')
  final String shopId;

  /// The order.
  @Body()
  final IncomingCreateOrder body;
}
