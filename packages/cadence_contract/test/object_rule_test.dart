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
    : .ok;

Checked<Address> readAddress(ObjectReader f) {
  final lines = f.required('lines', const Many(TextRule(maxLength: 20), minItems: 1, maxItems: 3));
  final postcode = f.required('postcode', const TextRule(maxLength: 10));
  final country = f.required('country', const TextRule(minLength: 2, maxLength: 2));
  f.check(() => postcodeMatchesCountry(country.value, postcode.value), fields: ['postcode', 'country']);
  return f.build(() => Address(lines.value, postcode.value, country.value));
}

Checked<Order> readOrder(ObjectReader f) {
  final customer = f.required('customer', const Email());
  final shipping = f.required('shipping', const ObjectRule(readAddress));
  final quantity = f.required('quantity', const Integer(min: 1));
  return f.build(() => Order(customer.value, shipping.value, quantity.value));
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
  for (final issue in result.issuesOrNull!.under(.body)) (issue.pointer!, issue.code),
];

/// Reads each kind of field: required, nullable, optional, and two with a default.
Checked<void> everyRead(ObjectReader f) {
  f
    ..required('a', const Integer())
    ..nullable('b', const Integer())
    ..optional('c', const Integer())
    ..withDefault('d', const Integer(), 3)
    ..withDefault('e', const Many(Integer()), const <int>[]);
  return f.build(() {});
}

/// Reads `a`, then reads its value before the read of `b`. Thus the read of the value throws in `describe`.
Checked<int> readValueEarly(ObjectReader f, void Function() onCheck) {
  final a = f.required('a', const Integer());
  f.check(() {
    onCheck();
    return .ok;
  });
  final value = a.value;
  f.required('b', const Integer());
  return Pass(value);
}

void main() {
  group('ObjectRule', () {
    test('an empty text is an empty object under fromText only, as the XML codec gives for {}', () {
      final optional = ObjectRule((f) {
        final note = f.optional('note', const TextRule());
        return f.build(() => note.value);
      });
      expect(optional.parse('', context: const ParseContext(coercion: .fromText)).isPass, isTrue);
      expect(optional.parse('').issuesOrNull!.single.code, 'cadence.type_mismatch');
      expect(order.parse('', context: const ParseContext(coercion: .fromText)).isFail, isTrue);
    });

    test('reads typed fields and builds the value', () {
      final value = order.parse(anOrder()).valueOrNull!;
      expect(value.customer, 'ada@example.com');
      expect(value.shipping.lines, ['1 Main St']);
      expect(value.quantity, 1);
    });

    test('a value that is not an object is a TypeMismatch, and the builder does not run', () {
      final issue = order.parse(['x']).issuesOrNull!.single;
      expect(issue.kind, sameKind(const TypeMismatch(expected: .object, received: .array)));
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
            return .ok;
          });
          return f.build(() => a.value);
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
        return Pass(a.value);
      }

      expect(causeOf(ObjectRule(wrong).parse({'a': 'x'})), isA<StateError>());
    });

    group('build', () {
      final rule = ObjectRule<(int, String)>((f) {
        final a = f.required('a', const Integer());
        final b = f.required('b', const TextRule());
        return f.build(() => (a.value, b.value));
      });

      test('gives the value of each field that passed', () {
        expect(rule.parse({'a': 7, 'b': 'x'}).valueOrNull, (7, 'x'));
      });

      test('gives the issues of each field that failed', () {
        expect(
          rule.parse({'a': 'x', 'b': 1}),
          isA<Fail<(int, String)>>().having((fail) => fail.issues.length, 'issues', 2),
        );
      });
    });

    test('the value of a field that did not pass throws, and the parse gives Unexpected', () {
      Checked<int> wrong(ObjectReader f) => Pass(f.required('a', const Integer()).value);

      expect(causeOf(ObjectRule(wrong).parse({'a': 'x'})), isA<StateError>());
    });

    group('absent and null', () {
      (Checked<Object?>, Checked<Object?>, Checked<Object?>) read(Field<Object?> Function(ObjectReader f) field) {
        final rule = ObjectRule<Object?>((f) {
          final value = field(f);
          return f.build(() => value.value);
        });
        return (rule.parse({'a': 7}), rule.parse({'a': null}), rule.parse(<String, Object?>{}));
      }

      test('required: present and not null', () {
        final (seven, isNull, absent) = read((f) => f.required('a', const Integer()));
        expect(seven.valueOrNull, 7);
        expect(isNull.issuesOrNull!.single.code, 'cadence.null_not_allowed');
        expect(absent.issuesOrNull!.single.code, 'cadence.required');
        expect(absent.issuesOrNull!.single.at, const IssuePath([FieldKey('a')]));
      });

      test('nullable: present, and can be null', () {
        final (seven, isNull, absent) = read((f) => f.nullable('a', const Integer()));
        expect(seven.valueOrNull, 7);
        expect((isNull.isPass, isNull.valueOrNull), (true, null));
        expect(absent.issuesOrNull!.single.code, 'cadence.required');
      });

      test('optional: absent or null gives null', () {
        final (seven, isNull, absent) = read((f) => f.optional('a', const Integer()));
        expect(seven.valueOrNull, 7);
        expect((isNull.isPass, isNull.valueOrNull), (true, null));
        expect((absent.isPass, absent.valueOrNull), (true, null));
      });

      test('withDefault: absent gives the fallback, and null is not allowed', () {
        final (seven, isNull, absent) = read((f) => f.withDefault('a', const Integer(), 3));
        expect(seven.valueOrNull, 7);
        expect(isNull.issuesOrNull!.single.code, 'cadence.null_not_allowed');
        expect(absent.valueOrNull, 3);
      });

      for (final (name, read) in <(String, Field<Object?> Function(ObjectReader))>[
        ('required', (f) => f.required('a', const Integer(max: 1))),
        ('nullable', (f) => f.nullable('a', const Integer(max: 1))),
        ('optional', (f) => f.optional('a', const Integer(max: 1))),
        ('withDefault', (f) => f.withDefault('a', const Integer(max: 1), 0)),
      ]) {
        test('$name parses a present value with its rule, under the key', () {
          final rule = ObjectRule<Object?>((f) {
            final field = read(f);
            return f.build(() => field.value);
          });

          final issue = rule.parse({'a': 7}).issuesOrNull!.single;

          expect((issue.at, issue.code), (const IssuePath([FieldKey('a')]), 'cadence.too_large'));
        });
      }
    });

    group('strict', () {
      test('a key that no read names is an UnknownField, with DidYouMean for a near key', () {
        final data = anOrder()
          ..['quantiy'] = 2
          ..['notes'] = 'x';
        expect(found(order.parse(data)), [
          ('/body/quantiy', 'cadence.unknown_field'),
          ('/body/notes', 'cadence.unknown_field'),
        ]);
        final issues = order.parse(data).issuesOrNull!.toList();
        expect(issues[0].params, {'name': 'quantiy'});
        expect(issues[0].hint, isA<DidYouMean>().having((h) => h.candidate, 'candidate', 'quantity'));
        expect(issues[1].hint, isNull);
      });

      group('a context that ignores unknown fields', () {
        Map<String, Object?> extra() {
          final data = anOrder()..['notes'] = 'x';
          (data['shipping']! as Map<String, Object?>)['region'] = 'NSW';
          return data;
        }

        const context = ParseContext(ignoreUnknownFields: true);

        test('reads the known keys, also in a nested object', () {
          expect(order.parse(extra(), context: context).isPass, isTrue);
        });

        test('keeps the setting in a deeper context', () {
          expect(order.parse(extra(), context: context.deeper()).isPass, isTrue);
        });

        test('is not the default', () {
          expect(order.parse(extra()).isPass, isFalse);
        });
      });

      test('a typo in a nested object is caught at its own path', () {
        final data = anOrder();
        (data['shipping']! as Map<String, Object?>)['postcdoe'] = '2000';
        final issue = order.parse(data).issuesOrNull!.single;
        expect(issue.under(.body).pointer, '/body/shipping/postcdoe');
        expect(issue.hint, isA<DidYouMean>().having((h) => h.candidate, 'candidate', 'postcode'));
      });

      test('unknown keys come with the issues of the fields, in one Fail', () {
        expect(found(order.parse(anOrder(quantity: 0)..['extra'] = 1)), [
          ('/body/quantity', 'cadence.too_small'),
          ('/body/extra', 'cadence.unknown_field'),
        ]);
      });

      group('strict', () {
        Checked<int> reader(ObjectReader f) {
          final a = f.required('a', const Integer());
          return f.build(() => a.value);
        }

        test('a rule that is not strict ignores other keys', () {
          expect(ObjectRule(reader, strict: false).parse({'a': 1, 'b': 2}).valueOrNull, 1);
        });

        test('a rule is strict by default', () {
          expect(ObjectRule(reader).parse({'a': 1, 'b': 2}).issuesOrNull!.single.code, 'cadence.unknown_field');
        });
      });

      test('a key that a failed read names is not unknown', () {
        expect(found(order.parse(anOrder(quantity: 'x'))), [('/body/quantity', 'cadence.type_mismatch')]);
      });
    });

    test('an object over maxKeysPerObject is TooLarge, and the builder does not run', () {
      final result = order.parse(
        anOrder(),
        context: const ParseContext(policy: ContractPolicy(maxKeysPerObject: 2)),
      );
      expect(result.issuesOrNull!.single.kind, sameKind(const TooLarge(Bound(measure: .items, limit: 2))));
    });

    test('stops at maxIssues', () {
      Checked<void> many(ObjectReader f) {
        f
          ..required('k0', const Integer())
          ..required('k1', const Integer())
          ..required('k2', const Integer())
          ..required('k3', const Integer())
          ..required('k4', const Integer());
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

    test('Schema.object gives the same rule', () {
      expect(Schema.object(readOrder).parse(anOrder()).isPass, isTrue);
    });

    test('describes an object with its required keys and its children', () {
      final description = const ObjectRule(readOrder, description: 'An order').describe();
      expect(description.description, 'An order');
      expect(description.constraints, {
        'required': ['customer', 'shipping', 'quantity'],
      });
      expect(description.children.keys, ['customer', 'shipping', 'quantity']);
      expect(description.children['shipping']!.children.keys, ['lines', 'postcode', 'country']);
    });

    test('describes a rule that is not strict, with the required reads', () {
      final data = const ObjectRule(everyRead, strict: false).describe().toData();
      expect(data['type'], 'object');
      expect(data['constraints'], {
        'required': ['a', 'b'],
        'strict': false,
      });
    });

    for (final (key, description) in <(String, Map<String, Object?>)>[
      ('a', {'type': 'integer'}),
      (
        'b',
        {
          'type': 'integer',
          'constraints': {'nullable': true},
        },
      ),
      (
        'c',
        {
          'type': 'integer',
          'constraints': {'nullable': true},
        },
      ),
      (
        'd',
        {
          'type': 'integer',
          'constraints': {'default': 3},
        },
      ),
      (
        'e',
        {
          'type': 'list',
          'constraints': {'default': <Object?>[]},
          'children': {
            'item': {'type': 'integer'},
          },
        },
      ),
    ]) {
      test('describes the read of the field $key', () {
        final children = const ObjectRule(everyRead).describe().toData()['children']! as Map<String, Object?>;
        expect(children[key], description);
      });
    }

    test('describe does not run checks', () {
      var runs = 0;
      ObjectRule<int>((f) => readValueEarly(f, () => runs++)).describe();
      expect(runs, 0);
    });

    test('describe keeps the reads before a field read that throws', () {
      expect(ObjectRule<int>((f) => readValueEarly(f, () {})).describe().children.keys, ['a']);
    });
  });
}
