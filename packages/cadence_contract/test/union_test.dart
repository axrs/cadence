import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/rule_matchers.dart';

sealed class Payment {
  const Payment();
}

final class Card extends Payment {
  const Card(this.token);
  final String token;
}

final class Invoice extends Payment {
  const Invoice(this.terms);
  final int terms;
}

final class Unknown extends Payment {
  const Unknown(this.type, this.data);
  final String type;
  final Map<String, Object?> data;
}

final class Unreadable extends Payment {
  const Unreadable(this.type, this.issues);
  final String type;
  final Issues issues;
}

Payment card(Map<String, Object?> f) => Card(f['token']! as String);
Payment invoice(Map<String, Object?> f) => Invoice(f['terms']! as int);
Payment unknown(String type, Map<String, Object?> data) => Unknown(type, data);
Payment unreadable(String type, Map<String, Object?> data, Issues issues) => Unreadable(type, issues);

const cardSchema = _Strict({'token': TextRule(minLength: 4)}, card);
const invoiceSchema = _Strict({'terms': Integer(min: 7, max: 60)}, invoice);
const payment = Union<Payment>('type', {'card': cardSchema, 'invoice': invoiceSchema});

/// The pointer and the code of each issue, as the body of a request shows them.
List<(String, String)> found(Checked<Object?> result) => [
  for (final issue in result.issuesOrNull!.prefixed(const FieldKey('payment')).under(.body))
    (issue.pointer!, issue.code),
];

void main() {
  group('Union', () {
    test('parses the variant that the discriminator names', () {
      expect(payment.parse({'type': 'card', 'token': 'tok_1'}).valueOrNull, isA<Card>());
      expect(payment.parse({'type': 'invoice', 'terms': 30}).valueOrNull, isA<Invoice>());
    });

    test('the variant does not get the discriminator', () {
      // `_Strict` gives `UnknownField` for a key that it does not know.
      expect(
        payment.parse({'type': 'card', 'token': 'tok_1', 'extra': 1}).issuesOrNull!.single.code,
        'cadence.unknown_field',
      );
    });

    test('a known variant with bad fields reports those fields, with the path of the JSON', () {
      expect(found(payment.parse({'type': 'invoice', 'terms': 90})), [('/body/payment/terms', 'cadence.too_large')]);
    });

    test('an unknown discriminator is NotOneOf, and the rule does not examine the other fields', () {
      final issue = payment.parse({'type': 'paypal', 'token': 1}).issuesOrNull!.single;
      expect(issue.under(.body).prefixed(const FieldKey('payment')).pointer, '/body/payment/type');
      expect(issue.kind, sameKind(const NotOneOf(['card', 'invoice'])));
      expect(issue.received, recorded('paypal'));
    });

    test('a missing discriminator is Required at the discriminator', () {
      expect(found(payment.parse({'token': 'tok_1'})), [('/body/payment/type', 'cadence.required')]);
    });

    test('a discriminator that is not a text is a TypeMismatch at the discriminator', () {
      final issue = payment.parse({'type': 7}).issuesOrNull!.single;
      expect(issue.kind, sameKind(const TypeMismatch(expected: .string, received: .integer)));
      expect(issue.at, const IssuePath([FieldKey('type')]));
      expect(issue.received, recorded(7));
    });

    test('a value that is not an object is a TypeMismatch', () {
      expect(
        payment.parse('card').issuesOrNull!.single.kind,
        sameKind(const TypeMismatch(expected: .object, received: .string)),
      );
    });

    test('unions and lists nest in each direction, and the pointer follows the JSON', () {
      const payments = Many(payment);
      expect(
        found(
          payments.parse([
            {'type': 'card', 'token': 'tok_1'},
            {'type': 'invoice', 'terms': 1},
          ]),
        ),
        [('/body/payment/1/terms', 'cadence.too_small')],
      );
    });

    group('lenient', () {
      const lenient = Union<Payment>(
        'type',
        {'card': cardSchema},
        unknown: unknown,
        onVariantFailure: VariantFailure.keep(unreadable),
      );

      test('an unknown discriminator gives the value of unknown, with the full object', () {
        final value = lenient.parse({'type': 'paypal', 'id': 1}).valueOrNull;
        expect(value, isA<Unknown>().having((u) => u.data, 'data', {'type': 'paypal', 'id': 1}));
      });

      test('a known variant that does not parse gives the value of keep, with the issues', () {
        final value = lenient.parse({'type': 'card'}).valueOrNull;
        expect(value, isA<Unreadable>().having((u) => u.issues.single.code, 'issue', 'cadence.required'));
      });

      test('a missing discriminator is still an issue', () {
        expect(lenient.parse(<String, Object?>{}).issuesOrNull!.single.code, 'cadence.required');
      });
    });

    group('tryEach', () {
      const tryEach = Union<Payment>(
        'type',
        {'card': cardSchema, 'invoice': invoiceSchema},
        fallback: .tryEach,
      );

      test('without a discriminator, gives the first variant that passes', () {
        expect(tryEach.parse({'terms': 30}).valueOrNull, isA<Invoice>());
      });

      test('a recursive union takes linear time, and a cause does not keep its own causes', () {
        Map<String, Object?> nested(int depth) => depth == 0 ? {'bad': 1} : {'child': nested(depth - 1)};
        final watch = Stopwatch()..start();
        final issue = _tree.parse(nested(30)).issuesOrNull!.single;
        expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
        expect(issue.kind, sameKind(const NoVariantMatched(discriminator: 'type')));
        expect(issue.causes!.map((c) => (c.at.pointer, c.code)), [
          ('/child', 'cadence.no_variant_matched'),
          ('/child', 'cadence.no_variant_matched'),
          ('/flag', 'cadence.required'),
        ]);
        expect(issue.causes!.every((c) => c.causes == null), isTrue);
      });

      test('if no variant passes, gives NoVariantMatched with the issues of each variant', () {
        final issue = tryEach.parse({'terms': 1}).issuesOrNull!.single;
        expect(issue.kind, sameKind(const NoVariantMatched(discriminator: 'type')));
        expect(issue.causes!.map((c) => (c.at.pointer, c.code)), [
          ('/token', 'cadence.required'),
          ('/terms', 'cadence.unknown_field'),
          ('/terms', 'cadence.too_small'),
        ]);
      });

      test('a discriminator that is there still selects the variant', () {
        expect(found(tryEach.parse({'type': 'card'})), [('/body/payment/token', 'cadence.required')]);
      });
    });

    test('describes the discriminator and each variant', () {
      expect(payment.describe().toData(), {
        'type': 'union',
        'constraints': {'discriminator': 'type'},
        'children': {'card': cardSchema.describe().toData(), 'invoice': invoiceSchema.describe().toData()},
      });
      const all = Union<Payment>(
        'kind',
        {},
        unknown: unknown,
        onVariantFailure: VariantFailure.keep(unreadable),
        fallback: .tryEach,
        description: 'A payment',
      );
      expect(all.describe().toData(), {
        'type': 'union',
        'constraints': {'discriminator': 'kind', 'acceptsUnknown': true, 'keepsFailures': true, 'tryEach': true},
        'description': 'A payment',
      });
    });
  });
}

/// A small object rule for these tests. It requires each field, and refuses a key that it does not know.
///
/// The object readers come later.
Schema<Payment> _treeOf() => _tree;

/// A recursive union with two variants. Each variant parses the field `child` again.
const _tree = Union<Payment>('type', {
  'leaf': _Strict({'child': Lazy(_treeOf, name: 'Tree')}, _node),
  'flagged': _Strict({'child': Lazy(_treeOf, name: 'Tree'), 'flag': Integer()}, _node),
}, fallback: .tryEach);

Payment _node(Map<String, Object?> fields) => const Invoice(0);

final class _Strict extends Schema<Payment> {
  const _Strict(this.fields, this.build);

  final Map<String, Schema<Object?>> fields;
  final Payment Function(Map<String, Object?> fields) build;

  @override
  Checked<Payment> check(ParseContext context, Object? data) {
    if (data is! Map<String, Object?>) return Fail(Issues.single(const Required()));
    final issues = <Issue>[];
    final values = <String, Object?>{};
    for (final MapEntry(:key, value: rule) in fields.entries) {
      if (!data.containsKey(key)) {
        issues.add(Issue(const Required(), at: IssuePath([FieldKey(key)])));
        continue;
      }
      switch (rule.parse(data[key], context: context)) {
        case Pass(:final value):
          values[key] = value;
        case Fail(issues: final fieldIssues):
          issues.addAll(fieldIssues.prefixed(FieldKey(key)));
      }
    }
    for (final key in data.keys.where((k) => !fields.containsKey(k))) {
      issues.add(Issue(UnknownField(key), at: IssuePath([FieldKey(key)])));
    }
    return issues.isEmpty ? Pass(build(values)) : Fail(Issues.of(issues.first, rest: issues.skip(1)));
  }

  @override
  SchemaDescription describe() =>
      SchemaDescription('object', children: {for (final e in fields.entries) e.key: e.value.describe()});
}
