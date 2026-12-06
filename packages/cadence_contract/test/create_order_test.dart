/// The hand-written `IncomingCreateOrderBody`. It parses, and gives every issue in one `Fail`.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/test_issue.dart';

typedef Address = ({List<String> lines, String postcode, String country});
typedef Line = ({String productId, int quantity, List<String> options});

sealed class Payment {
  const Payment();
}

final class CardPayment extends Payment {
  const CardPayment(this.token);
  final String token;
}

final class InvoicePayment extends Payment {
  const InvoicePayment(this.terms);
  final int terms;
}

typedef Order = ({
  String email,
  Address shipping,
  Address? billing,
  List<Line> lines,
  Payment payment,
  Map<String, String> metadata,
});

Checked<void> postcodeMatchesCountry(String country, String postcode) => country == 'AU' && postcode.length != 4
    ? Fail(
        Issues.of(
          Issue(
            const TestIssue('shop.postcode_country_mismatch', params: {'country': 'AU', 'expected': '4 digits'}),
            at: IssuePath.body / 'postcode',
          ),
        ),
      )
    : .ok;

Checked<Address> readAddress(ObjectReader f) {
  final lines = f.required('lines', const Many(TextRule(maxLength: 80), minItems: 1, maxItems: 3));
  final postcode = f.required('postcode', const TextRule(maxLength: 10));
  final country = f.required('country', const TextRule(minLength: 2, maxLength: 2));
  f.check(() => postcodeMatchesCountry(country.value, postcode.value), fields: ['postcode', 'country']);
  return f.build(() => (lines: lines.value, postcode: postcode.value, country: country.value));
}

Checked<String> readCustomer(ObjectReader f) {
  final email = f.required('email', const Email());
  f.required('name', const TextRule(minLength: 1));
  return f.build(() => email.value);
}

Checked<Address> readShipping(ObjectReader f) {
  final address = f.required('address', const ObjectRule(readAddress));
  return f.build(() => address.value);
}

Checked<String> readOption(ObjectReader f) {
  final name = f.required('name', const TextRule(maxLength: 20));
  f.required('value', const TextRule(maxLength: 20));
  return f.build(() => name.value);
}

Checked<Line> readLine(ObjectReader f) {
  final productId = f.required('productId', const TextRule(pattern: r'^prd_', patternName: 'product_id'));
  final quantity = f.required('quantity', const Integer(min: 1, max: 99));
  final options = f.withDefault(
    'options',
    const Many(ObjectRule(readOption), maxItems: 5, uniqueBy: 'name'),
    const <String>[],
  );
  return f.build(() => (productId: productId.value, quantity: quantity.value, options: options.value));
}

Checked<Payment> readCard(ObjectReader f) {
  final token = f.required('token', const SensitiveField(TextRule(minLength: 8)));
  return f.build(() => CardPayment(token.value));
}

Checked<Payment> readInvoice(ObjectReader f) {
  final terms = f.required('terms', const Integer(min: 7, max: 60));
  return f.build(() => InvoicePayment(terms.value));
}

Checked<Order> readOrder(ObjectReader f) {
  final email = f.required('customer', const ObjectRule(readCustomer));
  final shipping = f.required('shipping', const ObjectRule(readShipping));
  final billing = f.nullable('billing', const ObjectRule(readAddress));
  final lines = f.required('lines', const Many(ObjectRule(readLine), minItems: 1, maxItems: 50));
  final payment = f.required(
    'payment',
    const Union<Payment>('type', {'card': ObjectRule(readCard), 'invoice': ObjectRule(readInvoice)}),
  );
  final metadata = f.withDefault(
    'metadata',
    const MapOf(
      TextRule(maxLength: 500),
      maxKeys: 20,
      key: TextRule(pattern: r'^[a-z][a-z0-9_]{0,39}$', patternName: 'metadata_key'),
    ),
    const <String, String>{},
  );
  f.check(
    () => payment.value is InvoicePayment && billing.value == null
        ? Fail(
            Issues.of(
              Issue(
                const Required(),
                at: IssuePath.body / 'billing',
                hint: const Because('invoice payments need a billing address'),
              ),
            ),
          )
        : Checked.ok,
    fields: ['payment', 'billing'],
  );
  return f.build(
    () => (
      email: email.value,
      shipping: shipping.value,
      billing: billing.value,
      lines: lines.value,
      payment: payment.value,
      metadata: metadata.value,
    ),
  );
}

const createOrder = ObjectRule(readOrder);

Map<String, Object?> anAddress({String postcode = '2000'}) => {
  'lines': ['1 Main St'],
  'postcode': postcode,
  'country': 'AU',
};

Map<String, Object?> aBody() => {
  'customer': {'email': 'ada@example.com', 'name': 'Ada'},
  'shipping': {'address': anAddress()},
  'billing': null,
  'lines': [
    {'productId': 'prd_1', 'quantity': 2},
  ],
  'payment': {'type': 'card', 'token': 'tok_12345678'},
};

/// A body with an issue at each depth.
Map<String, Object?> aBadBody() => aBody()
  ..['customer'] = {'email': 'not-an-email', 'name': 'Ada'}
  ..['shipping'] = {'address': anAddress(postcode: '20000')}
  ..['lines'] = [
    {
      'productId': 'prd_1',
      'quantity': 1,
      'options': [
        {'name': 'gift', 'value': 'yes'},
        {'name': 'gift', 'value': 'no'},
      ],
      'optoins': <Object?>[],
    },
    {'productId': 'prd_2', 'quantity': 0},
  ]
  ..['payment'] = {'type': 'paypal'};

void main() {
  test('a correct body parses into typed values', () {
    final order = createOrder.parse(aBody()).valueOrNull!;
    expect(order.email, 'ada@example.com');
    expect(order.shipping.postcode, '2000');
    expect(order.billing, isNull);
    expect(order.lines.single.options, isEmpty);
    expect(order.payment, isA<CardPayment>());
    expect(order.metadata, isEmpty);
  });

  group('the body with an issue at each depth', () {
    final issues = createOrder.parse(aBadBody()).issuesOrNull!.under(.body);
    Issue at(String pointer) => issues.singleWhere((issue) => issue.pointer == pointer);

    test('gives every issue in one Fail', () {
      expect(
        issues.map((issue) => (issue.pointer, issue.code)),
        unorderedEquals([
          ('/body/customer/email', 'cadence.invalid_format'),
          ('/body/shipping/address/postcode', 'shop.postcode_country_mismatch'),
          ('/body/lines/1/quantity', 'cadence.too_small'),
          ('/body/lines/0/options/1/name', 'cadence.duplicate_item'),
          ('/body/lines/0/optoins', 'cadence.unknown_field'),
          ('/body/payment/type', 'cadence.not_one_of'),
        ]),
      );
    });

    test('a duplicate option names the first equal item and the field', () {
      expect(at('/body/lines/0/options/1/name').params, {'index': 0, 'by': 'name'});
    });

    test('an unknown key names the near key', () {
      expect(at('/body/lines/0/optoins').hint, isA<DidYouMean>().having((h) => h.candidate, 'candidate', 'options'));
    });

    test('an unknown variant lists the allowed types', () {
      expect(at('/body/payment/type').params, {
        'allowed': ['card', 'invoice'],
      });
    });
  });

  test('the cross-field check runs when the fields that it reads passed', () {
    final invoice = aBody()..['payment'] = {'type': 'invoice', 'terms': 30};
    expect(createOrder.parse(invoice).issuesOrNull!.under(.body).single.pointer, '/body/billing');
  });

  test('the cross-field check does not run when a field that it reads failed', () {
    final badInvoice = aBody()..['payment'] = {'type': 'invoice', 'terms': 1};
    expect(createOrder.parse(badInvoice).issuesOrNull!.single.code, 'cadence.too_small');
  });

  test('billing must be present, but can be null', () {
    expect(createOrder.parse(aBody()..remove('billing')).issuesOrNull!.single.code, 'cadence.required');
  });
}
