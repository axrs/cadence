// GENERATED CODE. Do not change this file. Run build_runner to write it again.

part of 'nested_contracts.dart';

/// The contract `IncomingAddress` of [IncomingAddress].
const _$IncomingAddressContract = Contract<IncomingAddress>(
  name: 'IncomingAddress',
  schema: ObjectRule(_$IncomingAddressRead),
  toData: _$IncomingAddressToData,
);

Checked<IncomingAddress> _$IncomingAddressRead(ObjectReader f) {
  final line1 = f.required('line1', const TextRule(minLength: 1, maxLength: 100));
  final postcode = f.optional('postcode', const TextRule());
  return f.build(() => IncomingAddress(line1: line1(), postcode: postcode()));
}

Object? _$IncomingAddressToData(IncomingAddress value) => {
  'line1': value.line1,
  'postcode': value.postcode,
};

/// The contract `IncomingOrderLine` of [IncomingOrderLine].
const _$IncomingOrderLineContract = Contract<IncomingOrderLine>(
  name: 'IncomingOrderLine',
  schema: ObjectRule(_$IncomingOrderLineRead),
  toData: _$IncomingOrderLineToData,
);

Checked<IncomingOrderLine> _$IncomingOrderLineRead(ObjectReader f) {
  final sku = f.required('sku', const TextRule());
  final quantity = f.required('quantity', const Integer(min: 1));
  return f.build(() => IncomingOrderLine(sku: sku(), quantity: quantity()));
}

Object? _$IncomingOrderLineToData(IncomingOrderLine value) => {
  'sku': value.sku,
  'quantity': value.quantity,
};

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
  final token = f.required('token', const SensitiveField(TextRule()));
  final last4 = f.optional('last4', const TextRule());
  return f.build(() => CardPayment(token: token(), last4: last4()));
}

/// Gives the Data of the variant [CardPayment], with no discriminator.
Map<String, Object?> _$CardPaymentToData(CardPayment value) => {
  'token': value.token,
  'last4': value.last4,
};

/// Reads the variant [InvoicePayment] of a union.
Checked<InvoicePayment> _$InvoicePaymentRead(ObjectReader f) {
  return f.build(() => const InvoicePayment());
}

/// Gives the Data of the variant [InvoicePayment], with no discriminator.
Map<String, Object?> _$InvoicePaymentToData(InvoicePayment value) => {};

/// The contract of the union [IncomingShape].
const _$IncomingShapeContract = Contract<IncomingShape>(
  name: 'IncomingShape',
  schema: Union<IncomingShape>(
    'kind',
    {
      'circle': ObjectRule<IncomingShape>(_$CircleRead),
    },
    onVariantFailure: VariantFailure.keep(IncomingShape.broken),
    fallback: UnionFallback.tryEach,
  ),
  toData: _$IncomingShapeToData,
);

Object? _$IncomingShapeToData(IncomingShape value) => switch (value) {
  final Circle variant => {'kind': 'circle', ..._$CircleToData(variant)},
  final BrokenShape variant => variant.toData(),
};

/// Reads the variant [Circle] of a union.
Checked<Circle> _$CircleRead(ObjectReader f) {
  final radius = f.required('radius', const Number(min: 0));
  return f.build(() => Circle(radius: radius()));
}

/// Gives the Data of the variant [Circle], with no discriminator.
Map<String, Object?> _$CircleToData(Circle value) => {
  'radius': value.radius,
};

/// The contract `IncomingCreateOrder` of [IncomingCreateOrder].
const _$IncomingCreateOrderContract = Contract<IncomingCreateOrder>(
  name: 'IncomingCreateOrder',
  schema: ObjectRule(_$IncomingCreateOrderRead),
  toData: _$IncomingCreateOrderToData,
);

Checked<IncomingCreateOrder> _$IncomingCreateOrderRead(ObjectReader f) {
  final shipping = f.required('shipping', IncomingAddress.contract.schema);
  final billing = f.nullable('billing', IncomingAddress.contract.schema);
  final lines = f.required('lines', Many(IncomingOrderLine.contract.schema));
  final payment = f.required('payment', IncomingPaymentMethod.contract.schema);
  final shapes = f.optional('shapes', MapOf(IncomingShape.contract.schema));
  return f.build(
    () => IncomingCreateOrder(
      shipping: shipping(),
      billing: billing(),
      lines: lines(),
      payment: payment(),
      shapes: shapes(),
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

/// The contract `OutgoingReceiptLine` of [OutgoingReceiptLine].
const _$OutgoingReceiptLineContract = Contract<OutgoingReceiptLine>(
  name: 'OutgoingReceiptLine',
  schema: ObjectRule(_$OutgoingReceiptLineRead),
  toData: _$OutgoingReceiptLineToData,
);

Checked<OutgoingReceiptLine> _$OutgoingReceiptLineRead(ObjectReader f) {
  final sku = f.required('sku', const TextRule());
  return f.build(() => OutgoingReceiptLine(sku: sku()));
}

Object? _$OutgoingReceiptLineToData(OutgoingReceiptLine value) => {
  'sku': value.sku,
};

/// The contract `OutgoingReceipt` of [OutgoingReceipt].
const _$OutgoingReceiptContract = Contract<OutgoingReceipt>(
  name: 'OutgoingReceipt',
  schema: ObjectRule(_$OutgoingReceiptRead),
  toData: _$OutgoingReceiptToData,
);

Checked<OutgoingReceipt> _$OutgoingReceiptRead(ObjectReader f) {
  final lines = f.required('lines', Many(OutgoingReceiptLine.contract.schema));
  final payment = f.nullable('payment', IncomingPaymentMethod.contract.schema);
  return f.build(() => OutgoingReceipt(lines: lines(), payment: payment()));
}

Object? _$OutgoingReceiptToData(OutgoingReceipt value) => {
  'lines': value.lines.map((item) => OutgoingReceiptLine.contract.toData(item)).toList(),
  'payment': value.payment == null ? null : IncomingPaymentMethod.contract.toData(value.payment!),
};

/// The request contract `IncomingCreateOrderRequest` of [IncomingCreateOrderRequest].
const _$IncomingCreateOrderRequestContract = RequestContract<IncomingCreateOrderRequest>(
  name: 'IncomingCreateOrderRequest',
  read: _$IncomingCreateOrderRequestRead,
  body: BodyRule.required,
);

Checked<IncomingCreateOrderRequest> _$IncomingCreateOrderRequestRead(RequestReader r) {
  final shopId = r.path('shopId', const TextRule());
  final body = r.body(IncomingCreateOrder.contract.schema);
  return r.build(() => IncomingCreateOrderRequest(shopId: shopId(), body: body()));
}
