import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_contract_gen/builder.dart';
import 'package:test/test.dart';

import 'fixtures/nested_contracts.dart';
import 'support/nested_twins.dart' as twin;
import 'support/resolve.dart';

const _order = {
  'shipping': {'line1': '1 Queen St'},
  'billing': null,
  'lines': [
    {'sku': 'LAMP', 'quantity': 2},
  ],
  'payment': {'type': 'card', 'token': 'tok_1'},
  'shapes': {
    'a': {'kind': 'circle', 'radius': 1.5},
    'b': {'kind': 'circle', 'radius': -1},
    'c': {'radius': 2},
  },
};

void main() {
  test('the part file is the same as the output of the generator', () async {
    final generated = generateContracts(
      await resolveLibrary('test/fixtures/nested_contracts.dart'),
      partOf: 'nested_contracts.dart',
    );
    expect(generated.errors, isEmpty);
    expect(
      generated.source,
      File('test/fixtures/nested_contracts.g.dart').readAsStringSync().replaceAll('\r\n', '\n'),
      reason: 'Run `dart run build_runner build` in cadence_contract_gen.',
    );
  });

  test('each nested contract and union gives the same snapshot as its hand-written twin', () {
    expect(IncomingPaymentMethod.contract.describe().toData(), twin.incomingPaymentMethod.describe().toData());
    expect(IncomingShape.contract.describe().toData(), twin.incomingShape.describe().toData());
    expect(IncomingCreateOrder.contract.describe().toData(), twin.incomingCreateOrder.describe().toData());
    expect(OutgoingReceipt.contract.describe().toData(), twin.outgoingReceipt.describe().toData());
    expect(
      IncomingCreateOrderRequest.contract.describe().toData(),
      twin.incomingCreateOrderRequest.describe().toData(),
    );
  });

  group('a nested body', () {
    late IncomingCreateOrder order;
    setUp(() => order = IncomingCreateOrder.contract.parse(_order).valueOrNull!);

    test('parses each level', () {
      expect((order.shipping.line1, order.billing, order.lines.single.quantity), ('1 Queen St', null, 2));
      expect(order.payment, isA<CardPayment>().having((card) => card.token, 'token', 'tok_1'));
    });

    test('parses a map of a union, and keeps a known shape that does not parse', () {
      expect(order.shapes!['a'], isA<Circle>().having((circle) => circle.radius, 'radius', 1.5));
      expect(order.shapes!['b'], isA<BrokenShape>());
    });

    test('tries each shape for an object with no kind', () {
      expect(order.shapes!['c'], isA<Circle>());
    });

    test('gives the same Data as the twin, with the type of the union', () {
      final data = IncomingCreateOrder.contract.encode(order);
      expect(data.valueOrNull, twin.incomingCreateOrder.encode(order).valueOrNull);
      expect(((data.valueOrNull! as Map)['payment'] as Map)['type'], 'card');
    });
  });

  test('an issue in a nested object points at its place in the JSON', () {
    final issues = IncomingCreateOrder.contract.parse({
      ..._order,
      'lines': [
        {'sku': 'LAMP', 'quantity': 0},
      ],
      'payment': {'type': 'card'},
    }).issuesOrNull!;
    expect(issues.map((issue) => issue.at.pointer).toSet(), {'/lines/0/quantity', '/payment/token'});
  });

  test('an unknown type of a union becomes a value, and its Data comes from the class', () {
    final payment = IncomingPaymentMethod.contract.parse({'type': 'crypto', 'coin': 'x'}).valueOrNull!;
    expect(payment, isA<OtherPayment>().having((other) => other.type, 'type', 'crypto'));
    expect(IncomingPaymentMethod.contract.toData(payment), {'type': 'crypto', 'coin': 'x'});
    expect(IncomingPaymentMethod.contract.toData(const InvoicePayment()), {'type': 'invoice'});
  });

  test('a request reads a nested body', () {
    final request = IncomingCreateOrderRequest.contract
        .parse(const RequestParts(path: {'shopId': 'shp_1'}, body: DecodedBody(_order)))
        .valueOrNull!;
    expect((request.shopId, request.body.lines.single.sku), ('shp_1', 'LAMP'));
  });

  test('the generator reports a union that is not sealed, and a subclass with no Data', () async {
    final generated = generateContracts(
      await resolveLibrary('test/invalid/invalid_unions.dart'),
      partOf: 'invalid_unions.dart',
    );
    expect(generated.errors, [
      'OpenUnion: a class with `@UnionContract` must be `sealed`.',
      'BrokenUnion: the subclass `Plain` has no `@Variant`, so it needs a method `toData`.',
    ]);
  });

  test('the members compare the nested values and the lists', () {
    final data = {..._order, 'shapes': null};
    final first = IncomingCreateOrder.contract.parse(data).valueOrNull!;
    final second = IncomingCreateOrder.contract.parse(data).valueOrNull!;
    expect(first, second);
    expect(first.hashCode, second.hashCode);
    expect(first.copyWith(lines: const []), isNot(second));
  });

  test('toString redacts a sensitive field', () {
    expect(const CardPayment(token: 'tok_1', last4: '4242').toString(), 'CardPayment(token: <redacted>, last4: 4242)');
  });

  test('copyWith of a variant can set a nullable field to null, and a variant with no fields copies itself', () {
    expect(
      const CardPayment(token: 'tok_1', last4: '4242').copyWith(last4: null),
      const CardPayment(token: 'tok_1', last4: null),
    );
    expect(const InvoicePayment().copyWith(), const InvoicePayment());
  });
}
