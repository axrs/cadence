import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/rule_matchers.dart';

/// The `OutgoingProduct`, written by hand.
final class OutgoingMoney {
  const OutgoingMoney({required this.amount, required this.currency});
  final String amount;
  final String currency;

  static const contract = Contract<OutgoingMoney>(name: 'OutgoingMoney', schema: ObjectRule(_read), toData: _toData);

  static Checked<OutgoingMoney> _read(ObjectReader f) {
    final amount = f.required('amount', const DecimalRule(maxScale: 2));
    final currency = f.required('currency', const TextRule(pattern: r'^[A-Z]{3}$', patternName: 'currency'));
    return f.build(() => OutgoingMoney(amount: amount().text, currency: currency()));
  }

  static Object? _toData(OutgoingMoney m) => {'amount': m.amount, 'currency': m.currency};
}

final class OutgoingProduct {
  const OutgoingProduct({
    required this.id,
    required this.name,
    required this.description,
    required this.price,
    required this.tags,
    required this.updatedAt,
  });

  final String id;
  final String name;
  final String? description;
  final OutgoingMoney price;
  final List<String>? tags;
  final DateTime updatedAt;

  static const contract = Contract<OutgoingProduct>(
    name: 'OutgoingProduct',
    schema: ObjectRule(_read),
    toData: _toData,
  );

  static Checked<OutgoingProduct> _read(ObjectReader f) {
    final id = f.required('id', const TextRule(pattern: r'^prd_', patternName: 'product_id'));
    final name = f.required('name', const TextRule(minLength: 1, maxLength: 120));
    final description = f.nullable('description', const TextRule(maxLength: 2000));
    final price = f.required('price', OutgoingMoney.contract.schema);
    final tags = f.nullable('tags', const Many(TextRule(maxLength: 20)));
    final updatedAt = f.required('updatedAt', const Timestamp());
    return f.build(
      () => OutgoingProduct(
        id: id(),
        name: name(),
        description: description(),
        price: price(),
        tags: tags(),
        updatedAt: updatedAt(),
      ),
    );
  }

  static Object? _toData(OutgoingProduct p) => {
    'id': p.id,
    'name': p.name,
    'description': p.description,
    'price': OutgoingMoney.contract.toData(p.price),
    'tags': p.tags,
    'updatedAt': DataTimestamp(p.updatedAt),
  };
}

OutgoingProduct aProduct({String id = 'prd_1', String name = 'Mug', String amount = '19.95'}) => OutgoingProduct(
  id: id,
  name: name,
  description: null,
  price: OutgoingMoney(amount: amount, currency: 'AUD'),
  tags: const ['kitchen'],
  updatedAt: DateTime.utc(2026, 12, 7, 9, 30),
);

Object? throwing(OutgoingMoney m) => throw StateError('bad');
Object? notData(OutgoingMoney m) => {'amount': Object()};

void main() {
  group('Contract', () {
    test('OutgoingProduct round-trips: encode, then parse, gives the same fields', () {
      final data = OutgoingProduct.contract.encode(aProduct()).valueOrNull!;
      expect(Data.debug(data), contains('"updatedAt": timestamp(2026-12-07T09:30:00.000Z)'));
      final back = OutgoingProduct.contract.parse(data).valueOrNull!;
      expect((back.id, back.name, back.description), ('prd_1', 'Mug', null));
      expect(back.tags, ['kitchen']);
      expect((back.price.amount, back.price.currency), ('19.95', 'AUD'));
      expect(back.updatedAt, DateTime.utc(2026, 12, 7, 9, 30));
      expect(Data.equals(OutgoingProduct.contract.encode(back).valueOrNull, data), isTrue);
    });

    test('each key is present, also when its value is null', () {
      final data = OutgoingProduct.contract.encode(aProduct()).valueOrNull! as Map<String, Object?>;
      expect(data, containsPair('description', null));
    });

    test('a value that its own schema refuses is a ContractViolation, with the issues as causes', () {
      final result = OutgoingProduct.contract.encode(aProduct(id: 'p1', name: '', amount: '1.999'));
      final issue = result.issuesOrNull!.single;
      expect(issue.kind, sameKind(const ContractViolation('OutgoingProduct', direction: Direction.outgoing)));
      expect(issue.status, 500);
      expect(issue.visibility, Visibility.internal);
      expect(issue.causes!.map((c) => (c.at.pointer, c.code)), [
        ('/id', 'cadence.invalid_format'),
        ('/name', 'cadence.too_small'),
        ('/price/amount', 'cadence.too_large'),
      ]);
    });

    test('the direction is in the issue', () {
      final result = OutgoingMoney.contract.encode(
        const OutgoingMoney(amount: 'x', currency: 'AUD'),
        direction: Direction.upstream,
      );
      expect(result.issuesOrNull!.single.status, 502);
    });

    test('toData that gives a value that is not Data is a ContractViolation', () {
      const contract = Contract<OutgoingMoney>(name: 'M', schema: ObjectRule(OutgoingMoney._read), toData: notData);
      final issue = contract.encode(const OutgoingMoney(amount: '1', currency: 'AUD')).issuesOrNull!.single;
      expect(issue.code, 'cadence.contract_violation');
      expect(issue.causes, isNull);
    });

    test('toData that throws gives Unexpected, and encode does not throw', () {
      const contract = Contract<OutgoingMoney>(name: 'M', schema: ObjectRule(OutgoingMoney._read), toData: throwing);
      final issue = contract.encode(const OutgoingMoney(amount: '1', currency: 'AUD')).issuesOrNull!.single;
      expect((issue.kind as Unexpected).error, isA<StateError>());
    });

    test('parse gives the issues of the schema', () {
      expect(OutgoingMoney.contract.parse({'amount': '1'}).issuesOrNull!.single.code, 'cadence.required');
      expect(OutgoingMoney.contract.toString(), 'Contract(OutgoingMoney)');
    });
  });
}
