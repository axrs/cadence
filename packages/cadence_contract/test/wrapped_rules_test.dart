import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/rule_matchers.dart';
import 'support/test_issue.dart';

final class ProductId {
  const ProductId(this.value);
  final String value;
}

bool isEven(int value) => value.isEven;
IssueKind oddQuantity(int value) => TestIssue('shop.odd_quantity', params: {'quantity': value});
int fail(int value) => throw StateError('bad');

const note = Nullable(TextRule(maxLength: 3, description: 'A note', examples: ['abc']));
const productId = Mapped(Uuid(), ProductId.new);
const evenQuantity = Refined(Integer(min: 2), isEven, oddQuantity);

void main() {
  // The function `namedWrapperTests` declares the tests of the group.
  // ignore: avoid-empty-test-groups
  group('a named schema in a wrapper', namedWrapperTests);

  group('Nullable', () {
    test('accepts null, and parses other values with the inner rule', () {
      expect(note.parse(null).isPass, isTrue);
      expect(note.parse(null).valueOrNull, isNull);
      expect(note.parse('ab').valueOrNull, 'ab');
      expect(note.parse('abcd').issuesOrNull!.single.code, 'cadence.too_large');
    });

    test('describes the inner rule with nullable: true', () {
      expect(note.describe().toData(), {
        'type': 'string',
        'constraints': {'maxLength': 3, 'nullable': true},
        'description': 'A note',
        'examples': ['abc'],
      });
    });

    test('a nullable list item keeps the path of the item', () {
      const items = Many(Nullable(Integer(max: 5)));
      expect(items.parse([null, 1, 9]).issuesOrNull!.single.at, const IssuePath([ItemIndex(2)]));
      expect(items.parse([null, 1]).valueOrNull, [null, 1]);
    });
  });

  group('Mapped', () {
    test('changes the parsed value', () {
      final id = productId.parse('0B6E3C1A-4F1E-4C4B-9D6E-2F1A3B4C5D6E').valueOrNull!;
      expect(id, isA<ProductId>().having((p) => p.value, 'value', '0b6e3c1a-4f1e-4c4b-9d6e-2f1a3b4c5d6e'));
    });

    test('keeps the issues of the inner rule, and does not call convert', () {
      const throws = Mapped(Integer(), fail);
      expect(throws.parse('x').issuesOrNull!.single.code, 'cadence.type_mismatch');
    });

    test('a convert function that throws gives Unexpected and does not throw', () {
      const throws = Mapped(Integer(), fail);
      expect(causeOf(throws.parse(1)), isA<StateError>());
    });

    test('describes the inner rule', () {
      expect(productId.describe(), const Uuid().describe());
    });
  });

  group('Refined', () {
    test('passes a value that passes the test', () {
      expect(evenQuantity.parse(4).valueOrNull, 4);
    });

    test('a value that fails the test gives the issue, with the received value', () {
      final issue = evenQuantity.parse(3).issuesOrNull!.single;
      expect(issue.code, 'shop.odd_quantity');
      expect(issue.params, {'quantity': 3});
      expect(issue.received, recorded(3));
    });

    test('records the received value, not the parsed value', () {
      const even = Refined(Integer(), isEven, oddQuantity);
      final issue = even.parse('3', context: const ParseContext(coercion: .fromText)).issuesOrNull!.single;
      expect(issue.received, recorded('3'));
    });

    test('does not test a value that the inner rule refuses', () {
      expect(evenQuantity.parse(1).issuesOrNull!.map((i) => i.code), ['cadence.too_small']);
    });

    test('does not record a map, which can hold a sensitive field', () {
      const passwords = Refined(ObjectRule(_readPasswords), _same, _notSame);
      final issue = passwords.parse({'password': 'hunter2', 'confirm': 'hunter3'}).issuesOrNull!.single;
      expect(issue.received, isA<Unrecorded>());
      expect('${Problem.issueToData(issue, forClient: true)}', isNot(contains('hunter')));
    });

    test('keeps only the length of a value of a sensitive rule', () {
      const pin = Refined(SensitiveField(TextRule()), _notAllSame, _weakPin);
      expect(pin.parse('1111').issuesOrNull!.single.received, isA<Redacted>().having((r) => r.length, 'length', 4));
    });

    test('a test that throws gives Unexpected', () {
      bool throws(int _) => throw StateError('bad');
      expect(causeOf(const Integer().refine(throws, oddQuantity).parse(1)), isA<StateError>());
    });

    test('describes the inner rule', () {
      expect(evenQuantity.describe(), const Integer(min: 2).describe());
    });
  });

  group('the fluent methods give the same rules', () {
    test('nullable, map and refine', () {
      expect(const Integer().nullable(), isA<Nullable<int>>());
      expect(const Uuid().map(ProductId.new), isA<Mapped<String, ProductId>>());
      expect(const Integer().refine(isEven, oddQuantity).parse(3).issuesOrNull!.single.code, 'shop.odd_quantity');
      expect(const Integer().nullable().map((v) => v ?? 0).parse(null).valueOrNull, 0);
    });
  });
}

/// A rule of text with the name `Sku` and an example, as a contract gives.
final class _NamedSku extends Schema<String> {
  const _NamedSku();

  @override
  Checked<String> check(ParseContext context, Object? data) => const TextRule().parse(data, context: context);

  @override
  SchemaDescription describe() => const SchemaDescription('string', examples: ['SKU-1'], name: 'Sku');
}

void namedWrapperTests() {
  for (final (name, wrapper, examples) in <(String, Schema<Object?>, List<Object?>)>[
    ('Nullable', const Nullable(_NamedSku()), ['SKU-1']),
    ('PersonalField', const PersonalField(_NamedSku()), ['SKU-1']),
    ('SensitiveField', const SensitiveField(_NamedSku()), <Object?>[]),
  ]) {
    test('$name keeps the name of the inner schema', () {
      expect(wrapper.describe().name, 'Sku');
    });

    test('$name gives the examples that it can show', () {
      expect(wrapper.describe().examples, examples);
    });
  }
}

/// Reads a password and its confirmation, both sensitive.
Checked<(String, String)> _readPasswords(ObjectReader f) {
  final password = f.required('password', const SensitiveField(TextRule()));
  final confirm = f.required('confirm', const SensitiveField(TextRule()));
  return f.build(() => (password.value, confirm.value));
}

bool _same((String, String) passwords) => passwords.$1 == passwords.$2;

IssueKind _notSame((String, String) _) => const Malformed('passwords');

bool _notAllSame(String pin) => pin.split('').toSet().length > 1;

IssueKind _weakPin(String _) => const Malformed('pin');
