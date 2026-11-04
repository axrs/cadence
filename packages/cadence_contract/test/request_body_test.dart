import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

typedef Refund = ({String paymentId, int amount, String? reason});

Checked<({int amount, String? reason})> readBody(ObjectReader f) {
  final amount = f.required('amount', const Integer(min: 1));
  final reason = f.optional('reason', const TextRule(maxLength: 200));
  return f.build(() => (amount: amount.value, reason: reason.value));
}

const refundBody = ObjectRule(readBody);

Checked<Refund> readRefund(RequestReader r) {
  final paymentId = r.path('paymentId', const TextRule(pattern: r'^pay_', patternName: 'payment_id'));
  final body = r.body(refundBody);
  return r.build(() => (paymentId: paymentId.value, amount: body.value.amount, reason: body.value.reason));
}

const createRefund = RequestContract<Refund>(name: 'IncomingCreateRefund', read: readRefund, body: .required);

List<(String?, String)> found(Checked<Object?> result) => [
  for (final issue in result.issuesOrNull!) (issue.pointer, issue.code),
];

RequestParts refund({String paymentId = 'pay_1', DecodedBody? body}) =>
    RequestParts(path: {'paymentId': paymentId}, body: body);

void main() {
  test('reads the path and the body into one value', () {
    final value = createRefund
        .parse(refund(body: const DecodedBody({'amount': 500, 'reason': 'damaged'})))
        .valueOrNull!;
    expect(value, (paymentId: 'pay_1', amount: 500, reason: 'damaged'));
  });

  test('the issues of the path and the body come back together, with /body pointers', () {
    final result = createRefund.parse(
      refund(
        paymentId: 'nope',
        body: const DecodedBody({'amount': 0, 'reasn': 'x'}),
      ),
    );
    expect(found(result), [
      ('/path/paymentId', 'cadence.invalid_format'),
      ('/body/amount', 'cadence.too_small'),
      ('/body/reasn', 'cadence.unknown_field'),
    ]);
    expect(result.issuesOrNull!.status, 422);
  });

  test('a JSON body is strict: a text is not a number', () {
    final result = createRefund.parse(refund(body: const DecodedBody({'amount': '500'})));
    expect(found(result), [('/body/amount', 'cadence.type_mismatch')]);
  });

  test('a body with only texts, for example a form, reads texts like the query', () {
    final result = createRefund.parse(refund(body: const DecodedBody({'amount': '500'}, textOnly: true)));
    expect(result.valueOrNull!.amount, 500);
  });

  test('a body that is not an object is a TypeMismatch at /body', () {
    expect(found(createRefund.parse(refund(body: const DecodedBody([1])))), [('/body', 'cadence.type_mismatch')]);
    expect(found(createRefund.parse(refund(body: const DecodedBody(null)))), [('/body', 'cadence.type_mismatch')]);
  });

  group('BodyRule', () {
    test('required: no body is one Required at /body', () {
      expect(found(createRefund.parse(refund())), [('/body', 'cadence.required')]);
    });

    test('none: a body is an UnknownField at /body, and no body passes', () {
      const getProduct = RequestContract<String>(name: 'IncomingGetProduct', read: _readId);
      expect(getProduct.parse(const RequestParts(path: {'id': 'a'})).valueOrNull, 'a');
      final result = getProduct.parse(const RequestParts(path: {'id': 'a'}, body: DecodedBody({})));
      expect(found(result), [('/body', 'cadence.unknown_field')]);
      expect(getProduct.body, BodyRule.none);
    });

    test('optional: bodyOr gives the fallback when there is no body, and parses a body', () {
      const contract = RequestContract<int>(name: 'Optional', read: _readOptional, body: .optional);
      expect(contract.parse(const RequestParts()).valueOrNull, 1);
      expect(contract.parse(const RequestParts(body: DecodedBody({'amount': 7}))).valueOrNull, 7);
      expect(
        found(contract.parse(const RequestParts(body: DecodedBody({'amount': -1})))),
        [('/body/amount', 'cadence.too_small')],
      );
    });

    test('optional: body without a body is Required at /body', () {
      const contract = RequestContract<int>(name: 'Optional', read: _readAmount, body: .optional);
      expect(found(contract.parse(const RequestParts())), [('/body', 'cadence.required')]);
    });
  });
}

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

Checked<int> _readAmount(RequestReader r) {
  final body = r.body(refundBody);
  return r.build(() => body.value.amount);
}

Checked<int> _readOptional(RequestReader r) {
  final body = r.bodyOr(refundBody, (amount: 1, reason: null));
  return r.build(() => body.value.amount);
}
