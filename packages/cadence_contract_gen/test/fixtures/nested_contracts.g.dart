// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

part of 'nested_contracts.dart';

/// The contract `IncomingAddress` of [IncomingAddress].
const _$IncomingAddressContract = Contract<IncomingAddress>(
  name: 'IncomingAddress',
  schema: ObjectRule(_$IncomingAddressRead),
  toData: _$IncomingAddressToData,
);

Checked<IncomingAddress> _$IncomingAddressRead(ObjectReader f) {
  final line1 = f.required('line1', const Described(TextRule(minLength: 1, maxLength: 100), 'The first line.'));
  final postcode = f.optional('postcode', const Described(TextRule(), 'The postcode, or `null`.'));
  return f.build(() => IncomingAddress(line1: line1.value, postcode: postcode.value));
}

Object? _$IncomingAddressToData(IncomingAddress value) => {
  'line1': value.line1,
  'postcode': value.postcode,
};

/// The members of [IncomingAddress]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$IncomingAddressMembers {
  /// The value as a [IncomingAddress]. Only [IncomingAddress] mixes in this mixin.
  IncomingAddress get _$value => this as IncomingAddress;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IncomingAddress && other.line1 == _$value.line1 && other.postcode == _$value.postcode;

  @override
  int get hashCode => Object.hashAll([_$value.line1, _$value.postcode]);

  @override
  String toString() => 'IncomingAddress(line1: ${_$value.line1}, postcode: ${_$value.postcode})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  IncomingAddress copyWith({
    String? line1,
    Object? postcode = _$keep,
  }) => IncomingAddress(
    line1: line1 ?? _$value.line1,
    postcode: identical(postcode, _$keep) ? _$value.postcode : postcode as String?,
  );
}

/// The contract `IncomingOrderLine` of [IncomingOrderLine].
const _$IncomingOrderLineContract = Contract<IncomingOrderLine>(
  name: 'IncomingOrderLine',
  schema: ObjectRule(_$IncomingOrderLineRead),
  toData: _$IncomingOrderLineToData,
);

Checked<IncomingOrderLine> _$IncomingOrderLineRead(ObjectReader f) {
  final sku = f.required('sku', const Described(TextRule(), 'The stock keeping unit.'));
  final quantity = f.required('quantity', const Described(Integer(min: 1), 'The quantity.'));
  return f.build(() => IncomingOrderLine(sku: sku.value, quantity: quantity.value));
}

Object? _$IncomingOrderLineToData(IncomingOrderLine value) => {
  'sku': value.sku,
  'quantity': value.quantity,
};

/// The members of [IncomingOrderLine]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$IncomingOrderLineMembers {
  /// The value as a [IncomingOrderLine]. Only [IncomingOrderLine] mixes in this mixin.
  IncomingOrderLine get _$value => this as IncomingOrderLine;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IncomingOrderLine && other.sku == _$value.sku && other.quantity == _$value.quantity;

  @override
  int get hashCode => Object.hashAll([_$value.sku, _$value.quantity]);

  @override
  String toString() => 'IncomingOrderLine(sku: ${_$value.sku}, quantity: ${_$value.quantity})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  IncomingOrderLine copyWith({
    String? sku,
    int? quantity,
  }) => IncomingOrderLine(
    sku: sku ?? _$value.sku,
    quantity: quantity ?? _$value.quantity,
  );
}

/// The contract of the union [IncomingPaymentMethod].
const _$IncomingPaymentMethodContract = Contract<IncomingPaymentMethod>(
  name: 'IncomingPaymentMethod',
  schema: Union<IncomingPaymentMethod>('type', {
    'card': ObjectRule<IncomingPaymentMethod>(_$CardPaymentRead),
    'invoice': ObjectRule<IncomingPaymentMethod>(_$InvoicePaymentRead),
  }, unknown: IncomingPaymentMethod.other),
  toData: _$IncomingPaymentMethodToData,
);

Object? _$IncomingPaymentMethodToData(IncomingPaymentMethod value) => switch (value) {
  final CardPayment variant => {'type': 'card', ..._$CardPaymentToData(variant)},
  final InvoicePayment variant => {'type': 'invoice', ..._$InvoicePaymentToData(variant)},
  final OtherPayment variant => variant.toData(),
};

/// Reads the variant [CardPayment] of a union.
Checked<CardPayment> _$CardPaymentRead(ObjectReader f) {
  final token = f.required('token', const Described(SensitiveField(TextRule()), 'The token of the card.'));
  final last4 = f.optional('last4', const Described(TextRule(), 'The last four digits, or `null`.'));
  return f.build(() => CardPayment(token: token.value, last4: last4.value));
}

/// Gives the Data of the variant [CardPayment], with no discriminator.
Map<String, Object?> _$CardPaymentToData(CardPayment value) => {
  'token': value.token,
  'last4': value.last4,
};

/// The members of [CardPayment]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$CardPaymentMembers {
  /// The value as a [CardPayment]. Only [CardPayment] mixes in this mixin.
  CardPayment get _$value => this as CardPayment;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is CardPayment && other.token == _$value.token && other.last4 == _$value.last4;

  @override
  int get hashCode => Object.hashAll([_$value.token, _$value.last4]);

  @override
  String toString() => 'CardPayment(token: <redacted>, last4: ${_$value.last4})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  CardPayment copyWith({
    String? token,
    Object? last4 = _$keep,
  }) => CardPayment(
    token: token ?? _$value.token,
    last4: identical(last4, _$keep) ? _$value.last4 : last4 as String?,
  );
}

/// Reads the variant [InvoicePayment] of a union.
Checked<InvoicePayment> _$InvoicePaymentRead(ObjectReader f) {
  return f.build(() => const InvoicePayment());
}

/// Gives the Data of the variant [InvoicePayment], with no discriminator.
Map<String, Object?> _$InvoicePaymentToData(InvoicePayment value) => {};

/// The members of [InvoicePayment]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$InvoicePaymentMembers {
  /// The value as a [InvoicePayment]. Only [InvoicePayment] mixes in this mixin.
  InvoicePayment get _$value => this as InvoicePayment;

  @override
  bool operator ==(Object other) => identical(this, other) || other is InvoicePayment;

  @override
  int get hashCode => (InvoicePayment).hashCode;

  @override
  String toString() => 'InvoicePayment()';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  InvoicePayment copyWith() => const InvoicePayment();
}

/// The contract of the union [IncomingShape].
const _$IncomingShapeContract = Contract<IncomingShape>(
  name: 'IncomingShape',
  schema: Union<IncomingShape>(
    'kind',
    {
      'circle': ObjectRule<IncomingShape>(_$CircleRead),
    },
    onVariantFailure: VariantFailure.keep(IncomingShape.broken),
    fallback: .tryEach,
  ),
  toData: _$IncomingShapeToData,
);

Object? _$IncomingShapeToData(IncomingShape value) => switch (value) {
  final Circle variant => {'kind': 'circle', ..._$CircleToData(variant)},
  final BrokenShape variant => variant.toData(),
};

/// Reads the variant [Circle] of a union.
Checked<Circle> _$CircleRead(ObjectReader f) {
  final radius = f.required('radius', const Described(Number(min: 0), 'The radius.'));
  return f.build(() => Circle(radius: radius.value));
}

/// Gives the Data of the variant [Circle], with no discriminator.
Map<String, Object?> _$CircleToData(Circle value) => {
  'radius': value.radius,
};

/// The members of [Circle]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$CircleMembers {
  /// The value as a [Circle]. Only [Circle] mixes in this mixin.
  Circle get _$value => this as Circle;

  @override
  bool operator ==(Object other) => identical(this, other) || other is Circle && other.radius == _$value.radius;

  @override
  int get hashCode => Object.hashAll([_$value.radius]);

  @override
  String toString() => 'Circle(radius: ${_$value.radius})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  Circle copyWith({
    double? radius,
  }) => Circle(
    radius: radius ?? _$value.radius,
  );
}

/// The contract `IncomingCreateOrder` of [IncomingCreateOrder].
const _$IncomingCreateOrderContract = Contract<IncomingCreateOrder>(
  name: 'IncomingCreateOrder',
  schema: ObjectRule(_$IncomingCreateOrderRead),
  toData: _$IncomingCreateOrderToData,
);

Checked<IncomingCreateOrder> _$IncomingCreateOrderRead(ObjectReader f) {
  final shipping = f.required('shipping', Described(IncomingAddress.contract.schema, 'The address for the delivery.'));
  final billing = f.nullable(
    'billing',
    Described(
      IncomingAddress.contract.schema,
      'The address for the invoice. An explicit `null` means the same as [shipping].',
    ),
  );
  final lines = f.required('lines', Described(Many(IncomingOrderLine.contract.schema), 'The lines.'));
  final payment = f.required('payment', Described(IncomingPaymentMethod.contract.schema, 'The payment.'));
  final shapes = f.optional(
    'shapes',
    Described(MapOf(IncomingShape.contract.schema), 'The shapes, by name, or `null`.'),
  );
  return f.build(
    () => IncomingCreateOrder(
      shipping: shipping.value,
      billing: billing.value,
      lines: lines.value,
      payment: payment.value,
      shapes: shapes.value,
    ),
  );
}

Object? _$IncomingCreateOrderToData(IncomingCreateOrder value) => {
  'shipping': IncomingAddress.contract.toData(value.shipping),
  'billing': value.billing == null ? null : IncomingAddress.contract.toData(value.billing!),
  'lines': value.lines.map((item) => IncomingOrderLine.contract.toData(item)).toList(),
  'payment': IncomingPaymentMethod.contract.toData(value.payment),
  'shapes': value.shapes?.map((key, item) => MapEntry(key, IncomingShape.contract.toData(item))),
};

/// The members of [IncomingCreateOrder]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$IncomingCreateOrderMembers {
  /// The value as a [IncomingCreateOrder]. Only [IncomingCreateOrder] mixes in this mixin.
  IncomingCreateOrder get _$value => this as IncomingCreateOrder;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IncomingCreateOrder &&
          other.shipping == _$value.shipping &&
          other.billing == _$value.billing &&
          ValueEquality.equals(other.lines, _$value.lines) &&
          other.payment == _$value.payment &&
          ValueEquality.equals(other.shapes, _$value.shapes);

  @override
  int get hashCode => Object.hashAll([
    _$value.shipping,
    _$value.billing,
    ValueEquality.hash(_$value.lines),
    _$value.payment,
    ValueEquality.hash(_$value.shapes),
  ]);

  @override
  String toString() =>
      'IncomingCreateOrder(shipping: ${_$value.shipping}, billing: ${_$value.billing}, lines: ${_$value.lines}, payment: ${_$value.payment}, shapes: ${_$value.shapes})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  IncomingCreateOrder copyWith({
    IncomingAddress? shipping,
    Object? billing = _$keep,
    List<IncomingOrderLine>? lines,
    IncomingPaymentMethod? payment,
    Object? shapes = _$keep,
  }) => IncomingCreateOrder(
    shipping: shipping ?? _$value.shipping,
    billing: identical(billing, _$keep) ? _$value.billing : billing as IncomingAddress?,
    lines: lines ?? _$value.lines,
    payment: payment ?? _$value.payment,
    shapes: identical(shapes, _$keep) ? _$value.shapes : shapes as Map<String, IncomingShape>?,
  );
}

/// The contract `OutgoingReceiptLine` of [OutgoingReceiptLine].
const _$OutgoingReceiptLineContract = Contract<OutgoingReceiptLine>(
  name: 'OutgoingReceiptLine',
  schema: ObjectRule(_$OutgoingReceiptLineRead),
  toData: _$OutgoingReceiptLineToData,
);

Checked<OutgoingReceiptLine> _$OutgoingReceiptLineRead(ObjectReader f) {
  final sku = f.required('sku', const Described(TextRule(), 'The stock keeping unit.'));
  return f.build(() => OutgoingReceiptLine(sku: sku.value));
}

Object? _$OutgoingReceiptLineToData(OutgoingReceiptLine value) => {
  'sku': value.sku,
};

/// The members of [OutgoingReceiptLine]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$OutgoingReceiptLineMembers {
  /// The value as a [OutgoingReceiptLine]. Only [OutgoingReceiptLine] mixes in this mixin.
  OutgoingReceiptLine get _$value => this as OutgoingReceiptLine;

  @override
  bool operator ==(Object other) => identical(this, other) || other is OutgoingReceiptLine && other.sku == _$value.sku;

  @override
  int get hashCode => Object.hashAll([_$value.sku]);

  @override
  String toString() => 'OutgoingReceiptLine(sku: ${_$value.sku})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  OutgoingReceiptLine copyWith({
    String? sku,
  }) => OutgoingReceiptLine(
    sku: sku ?? _$value.sku,
  );
}

/// The contract `OutgoingReceipt` of [OutgoingReceipt].
const _$OutgoingReceiptContract = Contract<OutgoingReceipt>(
  name: 'OutgoingReceipt',
  schema: ObjectRule(_$OutgoingReceiptRead),
  toData: _$OutgoingReceiptToData,
);

Checked<OutgoingReceipt> _$OutgoingReceiptRead(ObjectReader f) {
  final lines = f.required('lines', Described(Many(OutgoingReceiptLine.contract.schema), 'The lines.'));
  final payment = f.nullable('payment', Described(IncomingPaymentMethod.contract.schema, 'The payment, or `null`.'));
  return f.build(() => OutgoingReceipt(lines: lines.value, payment: payment.value));
}

Object? _$OutgoingReceiptToData(OutgoingReceipt value) => {
  'lines': value.lines.map((item) => OutgoingReceiptLine.contract.toData(item)).toList(),
  'payment': value.payment == null ? null : IncomingPaymentMethod.contract.toData(value.payment!),
};

/// The members of [OutgoingReceipt]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$OutgoingReceiptMembers {
  /// The value as a [OutgoingReceipt]. Only [OutgoingReceipt] mixes in this mixin.
  OutgoingReceipt get _$value => this as OutgoingReceipt;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OutgoingReceipt && ValueEquality.equals(other.lines, _$value.lines) && other.payment == _$value.payment;

  @override
  int get hashCode => Object.hashAll([ValueEquality.hash(_$value.lines), _$value.payment]);

  @override
  String toString() => 'OutgoingReceipt(lines: ${_$value.lines}, payment: ${_$value.payment})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  OutgoingReceipt copyWith({
    List<OutgoingReceiptLine>? lines,
    Object? payment = _$keep,
  }) => OutgoingReceipt(
    lines: lines ?? _$value.lines,
    payment: identical(payment, _$keep) ? _$value.payment : payment as IncomingPaymentMethod?,
  );
}

/// The request contract `IncomingCreateOrderRequest` of [IncomingCreateOrderRequest].
const _$IncomingCreateOrderRequestContract = RequestContract<IncomingCreateOrderRequest>(
  name: 'IncomingCreateOrderRequest',
  read: _$IncomingCreateOrderRequestRead,
  body: BodyRule.required,
  toRequest: _$IncomingCreateOrderRequestToRequest,
);

Checked<IncomingCreateOrderRequest> _$IncomingCreateOrderRequestRead(RequestReader r) {
  final shopId = r.path('shopId', const Described(TextRule(), 'The shop.'));
  final body = r.body(Described(IncomingCreateOrder.contract.schema, 'The order.'));
  return r.build(() => IncomingCreateOrderRequest(shopId: shopId.value, body: body.value));
}

/// Gives the parts of a request for [value], for a client.
ClientRequestParts _$IncomingCreateOrderRequestToRequest(IncomingCreateOrderRequest value) => ClientRequestParts(
  path: {
    'shopId': RequestText.of(value.shopId)!,
  },
  body: IncomingCreateOrder.contract.toData(value.body),
);

/// The members of [IncomingCreateOrderRequest]: `==`, `hashCode`, `toString` and `copyWith`. Mix it in to use them.
mixin _$IncomingCreateOrderRequestMembers {
  /// The value as a [IncomingCreateOrderRequest]. Only [IncomingCreateOrderRequest] mixes in this mixin.
  IncomingCreateOrderRequest get _$value => this as IncomingCreateOrderRequest;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IncomingCreateOrderRequest && other.shopId == _$value.shopId && other.body == _$value.body;

  @override
  int get hashCode => Object.hashAll([_$value.shopId, _$value.body]);

  @override
  String toString() => 'IncomingCreateOrderRequest(shopId: ${_$value.shopId}, body: ${_$value.body})';

  /// Gives a copy of the value. Each value that you give replaces the value of its field.
  IncomingCreateOrderRequest copyWith({
    String? shopId,
    IncomingCreateOrder? body,
  }) => IncomingCreateOrderRequest(
    shopId: shopId ?? _$value.shopId,
    body: body ?? _$value.body,
  );
}

/// The default value of a nullable parameter of `copyWith`: keep the value of the field.
const Object _$keep = Object();
