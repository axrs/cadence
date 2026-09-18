import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/rule_matchers.dart';
import 'support/test_issue.dart';

final class Address {
  const Address(this.lines, this.postcode, this.country);
  final List<String> lines;
  final String postcode;
  final String country;
}

final class Order {
  const Order(this.customer, this.shipping, this.quantity);
  final String customer;
  final Address shipping;
  final int quantity;
}

Checked<void> postcodeMatchesCountry(String country, String postcode) => country == 'AU' && postcode.length != 4
    ? Fail(Issues.of(Issue(const TestIssue('shop.postcode_country_mismatch'), at: IssuePath.body / 'postcode')))
    : Checked.ok;

Checked<Address> readAddress(ObjectReader f) {
  final lines = f.required('lines', const Many(TextRule(maxLength: 20), minItems: 1, maxItems: 3));
  final postcode = f.required('postcode', const TextRule(maxLength: 10));
  final country = f.required('country', const TextRule(minLength: 2, maxLength: 2));
  f.check(() => postcodeMatchesCountry(country(), postcode()), fields: ['postcode', 'country']);
  return f.build(() => Address(lines(), postcode(), country()));
}

Checked<Order> readOrder(ObjectReader f) {
  final customer = f.required('customer', const Email());
  final shipping = f.required('shipping', const ObjectRule(readAddress));
  final quantity = f.required('quantity', const Integer(min: 1));
  return f.build(() => Order(customer(), shipping(), quantity()));
}

const order = ObjectRule(readOrder);

Map<String, Object?> anOrder({Object? postcode = '2000', Object? quantity = 1}) => {
  'customer': 'ada@example.com',
  'shipping': {
    'lines': ['1 Main St'],
    'postcode': postcode,
    'country': 'AU',
  },
  'quantity': quantity,
};

/// The pointer and the code of each issue, as the body of a request shows them.
List<(String, String)> found(Checked<Object?> result) => [
  for (final issue in result.issuesOrNull!.under(IssueSource.body)) (issue.pointer!, issue.code),
];

void main() {
  group('ObjectRule', () {
    test('reads typed fields and builds the value', () {
      final value = order.parse(anOrder()).valueOrNull!;
      expect(value.customer, 'ada@example.com');
      expect(value.shipping.lines, ['1 Main St']);
      expect(value.quantity, 1);
    });

    test('a value that is not an object is a TypeMismatch, and the builder does not run', () {
      final issue = order.parse(['x']).issuesOrNull!.single;
      expect(issue.kind, sameKind(const TypeMismatch(expected: DataType.object, received: DataType.array)));
    });

    test('collects the issues of every field at every depth in one Fail', () {
      final data = anOrder(quantity: 0)
        ..['customer'] = 'not an email'
        ..['shipping'] = {
          'lines': <Object?>[],
          'country': 'AUS',
        };
      expect(found(order.parse(data)), [
        ('/body/customer', 'cadence.invalid_format'),
        ('/body/shipping/lines', 'cadence.too_small'),
        ('/body/shipping/postcode', 'cadence.required'),
        ('/body/shipping/country', 'cadence.too_large'),
        ('/body/quantity', 'cadence.too_small'),
      ]);
    });

    test('an absent field is Required at its key', () {
      expect(found(order.parse(<String, Object?>{'customer': 'ada@example.com', 'quantity': 1})), [
        ('/body/shipping', 'cadence.required'),
      ]);
    });

    test('a field that is present but not an object gives one issue, not an issue for each child', () {
      expect(found(order.parse(anOrder()..['shipping'] = 'express')), [('/body/shipping', 'cadence.type_mismatch')]);
    });

    group('check', () {
      test('a check reports relative to its object, under the position of the object', () {
        expect(found(order.parse(anOrder(postcode: '20000'))), [
          ('/body/shipping/postcode', 'shop.postcode_country_mismatch'),
        ]);
      });

      test('a check does not run if a field that it reads failed', () {
        final data = anOrder()
          ..['shipping'] = {
            'lines': ['x'],
            'postcode': '20000',
            'country': 'A',
          };
        expect(found(order.parse(data)), [('/body/shipping/country', 'cadence.too_small')]);
      });

      test('a check without fields runs only if all fields until now passed', () {
        var runs = 0;
        Checked<int> reader(ObjectReader f) {
          final a = f.required('a', const Integer());
          f.check(() {
            runs++;
            return Checked.ok;
          });
          return f.build(a.call);
        }

        ObjectRule(reader)
          ..parse({'a': 'x'})
          ..parse({'a': 1});
        expect(runs, 1);
      });
    });

    test('reading a field that did not pass throws, and the parse gives Unexpected', () {
      Checked<int> wrong(ObjectReader f) {
        final a = f.required('a', const Integer());
        return Pass(a());
      }

      expect(causeOf(ObjectRule(wrong).parse({'a': 'x'})), isA<StateError>());
    });

    test('a nullable type can pass with null', () {
      Checked<int?> reader(ObjectReader f) {
        final a = f.required('a', const Nullable(Integer()));
        return f.build(a.call);
      }

      final result = ObjectRule(reader).parse({'a': null});
      expect(result.isPass, isTrue);
      expect(result.valueOrNull, isNull);
    });

    test('an object over maxKeysPerObject is TooLarge, and the builder does not run', () {
      final result = order.parse(
        anOrder(),
        context: const ParseContext(policy: ContractPolicy(maxKeysPerObject: 2)),
      );
      expect(result.issuesOrNull!.single.kind, sameKind(const TooLarge(Bound(measure: Measure.items, limit: 2))));
    });

    test('stops at maxIssues', () {
      Checked<void> many(ObjectReader f) {
        for (var i = 0; i < 5; i++) {
          f.required('k$i', const Integer());
        }
        return f.build(() {});
      }

      final result = ObjectRule(many).parse(
        <String, Object?>{},
        context: const ParseContext(policy: ContractPolicy(maxIssues: 2)),
      );
      expect(result.issuesOrNull!.map((i) => i.code), [
        'cadence.required',
        'cadence.required',
        'cadence.too_many_issues',
      ]);
    });

    test('Schema.object gives the same rule, and describes an object', () {
      expect(Schema.object(readOrder).parse(anOrder()).isPass, isTrue);
      expect(const ObjectRule(readOrder, description: 'An order').describe().toData(), {
        'type': 'object',
        'description': 'An order',
      });
    });
  });
}
