// The hand-written twin of each generated contract in `fixtures/nested_contracts.dart`. A nested field uses the
// `schema` of the hand-written twin, and a union uses the `Union` rule.
import 'package:cadence_contract/cadence_contract.dart';

import '../fixtures/nested_contracts.dart';

/// The twin of `IncomingAddress.contract`.
const incomingAddress = Contract<IncomingAddress>(
  name: 'IncomingAddress',
  schema: ObjectRule(_readAddress),
  toData: _addressData,
);

Checked<IncomingAddress> _readAddress(ObjectReader f) {
  final line1 = f.required('line1', const TextRule(minLength: 1, maxLength: 100));
  final postcode = f.optional('postcode', const TextRule());
  return f.build(() => IncomingAddress(line1: line1(), postcode: postcode()));
}

Object? _addressData(IncomingAddress a) => {'line1': a.line1, 'postcode': a.postcode};

/// The twin of `IncomingOrderLine.contract`.
const incomingOrderLine = Contract<IncomingOrderLine>(
  name: 'IncomingOrderLine',
  schema: ObjectRule(_readLine),
  toData: _lineData,
);

Checked<IncomingOrderLine> _readLine(ObjectReader f) {
  final sku = f.required('sku', const TextRule());
  final quantity = f.required('quantity', const Integer(min: 1));
  return f.build(() => IncomingOrderLine(sku: sku(), quantity: quantity()));
}

Object? _lineData(IncomingOrderLine l) => {'sku': l.sku, 'quantity': l.quantity};

/// The twin of `IncomingPaymentMethod.contract`.
const incomingPaymentMethod = Contract<IncomingPaymentMethod>(
  name: 'IncomingPaymentMethod',
  schema: Union<IncomingPaymentMethod>('type', {
    'card': ObjectRule<IncomingPaymentMethod>(_readCard),
    'invoice': ObjectRule<IncomingPaymentMethod>(_readInvoice),
  }, unknown: IncomingPaymentMethod.other),
  toData: _paymentData,
);

Checked<CardPayment> _readCard(ObjectReader f) {
  final token = f.required('token', const TextRule().sensitive());
  final last4 = f.optional('last4', const TextRule());
  return f.build(() => CardPayment(token: token(), last4: last4()));
}

Checked<InvoicePayment> _readInvoice(ObjectReader f) => f.build(() => const InvoicePayment());

Object? _paymentData(IncomingPaymentMethod p) => switch (p) {
  CardPayment(:final token, :final last4) => {'type': 'card', 'token': token, 'last4': last4},
  InvoicePayment() => {'type': 'invoice'},
  final OtherPayment other => other.toData(),
};

/// The twin of `IncomingShape.contract`.
const incomingShape = Contract<IncomingShape>(
  name: 'IncomingShape',
  schema: Union<IncomingShape>(
    'kind',
    {'circle': ObjectRule<IncomingShape>(_readCircle)},
    onVariantFailure: VariantFailure.keep(IncomingShape.broken),
    fallback: UnionFallback.tryEach,
  ),
  toData: _shapeData,
);

Checked<Circle> _readCircle(ObjectReader f) {
  final radius = f.required('radius', const Number(min: 0));
  return f.build(() => Circle(radius: radius()));
}

Object? _shapeData(IncomingShape s) => s.toData();

/// The twin of `IncomingCreateOrder.contract`.
const incomingCreateOrder = Contract<IncomingCreateOrder>(
  name: 'IncomingCreateOrder',
  schema: ObjectRule(_readOrder),
  toData: _orderData,
);

Checked<IncomingCreateOrder> _readOrder(ObjectReader f) {
  final shipping = f.required('shipping', incomingAddress.schema);
  final billing = f.nullable('billing', incomingAddress.schema);
  final lines = f.required('lines', Many(incomingOrderLine.schema));
  final payment = f.required('payment', incomingPaymentMethod.schema);
  final shapes = f.optional('shapes', MapOf(incomingShape.schema));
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

Object? _orderData(IncomingCreateOrder o) => {
  'shipping': incomingAddress.toData(o.shipping),
  'billing': o.billing == null ? null : incomingAddress.toData(o.billing!),
  'lines': [for (final line in o.lines) incomingOrderLine.toData(line)],
  'payment': incomingPaymentMethod.toData(o.payment),
  'shapes': o.shapes?.map((name, shape) => MapEntry(name, incomingShape.toData(shape))),
};

/// The twin of `OutgoingReceipt.contract`.
const outgoingReceipt = Contract<OutgoingReceipt>(
  name: 'OutgoingReceipt',
  schema: ObjectRule(_readReceipt),
  toData: _receiptData,
);

Checked<OutgoingReceipt> _readReceipt(ObjectReader f) {
  final lines = f.required('lines', const Many(ObjectRule(_readReceiptLine)));
  final payment = f.nullable('payment', incomingPaymentMethod.schema);
  return f.build(() => OutgoingReceipt(lines: lines(), payment: payment()));
}

Checked<OutgoingReceiptLine> _readReceiptLine(ObjectReader f) {
  final sku = f.required('sku', const TextRule());
  return f.build(() => OutgoingReceiptLine(sku: sku()));
}

Object? _receiptData(OutgoingReceipt r) => {
  'lines': [
    for (final line in r.lines) {'sku': line.sku},
  ],
  'payment': r.payment == null ? null : incomingPaymentMethod.toData(r.payment!),
};

/// The twin of `IncomingCreateOrderRequest.contract`.
const incomingCreateOrderRequest = RequestContract<IncomingCreateOrderRequest>(
  name: 'IncomingCreateOrderRequest',
  body: BodyRule.required,
  read: _readRequest,
);

Checked<IncomingCreateOrderRequest> _readRequest(RequestReader r) {
  final shopId = r.path('shopId', const TextRule());
  final body = r.body(incomingCreateOrder.schema);
  return r.build(() => IncomingCreateOrderRequest(shopId: shopId(), body: body()));
}
