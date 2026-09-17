import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// An even integer. Under `Coercion.fromText` it also reads a text.
final class EvenInt extends Schema<int> {
  const EvenInt();

  @override
  Checked<int> check(Object? data, ParseContext context) {
    final value = switch ((data, context.coercion)) {
      (final int i, _) => i,
      (final String s, Coercion.fromText) => int.tryParse(s),
      _ => null,
    };
    if (value == null) {
      return Fail(
        Issues.of(
          Issue(
            const TypeMismatch(expected: DataType.integer, received: DataType.string),
            received: Recorded(data),
          ),
        ),
      );
    }
    if (value.isOdd) return Fail(Issues.single(const NotMultipleOf(2)));
    return Pass(value);
  }

  @override
  SchemaDescription describe() => const SchemaDescription('integer', constraints: {'multipleOf': 2});
}

/// A list of items, for the test of a composite schema. It collects the issues of every item.
final class ListOf<T> extends Schema<List<T>> {
  const ListOf(this.item);

  final Schema<T> item;

  @override
  Checked<List<T>> check(Object? data, ParseContext context) {
    if (data is! List<Object?>) {
      return Fail(Issues.single(const TypeMismatch(expected: DataType.array, received: DataType.object)));
    }
    return Checked.all([
      for (var i = 0; i < data.length; i++)
        item.parse(data[i], context: context).mapIssues((issues) => issues.prefixed(ItemIndex(i))),
    ]);
  }

  @override
  SchemaDescription describe() => SchemaDescription('list', children: {'item': item.describe()});
}

final class Throws extends Schema<int> {
  const Throws();

  @override
  Checked<int> check(Object? data, ParseContext context) => throw StateError('bug');

  @override
  SchemaDescription describe() => const SchemaDescription('integer');
}

void main() {
  group('parse', () {
    test('gives the value', () {
      expect(const EvenInt().parse(4).valueOrNull, 4);
    });

    test('uses strict coercion by default', () {
      expect(const EvenInt().parse('4').issuesOrNull!.single.code, 'cadence.type_mismatch');
      expect(const EvenInt().parse('4', context: const ParseContext(coercion: Coercion.fromText)).valueOrNull, 4);
    });

    test('a composite schema collects the issues of every part, with their paths', () {
      final issues = const ListOf(EvenInt()).parse([2, 3, 'x', 4, 5]).issuesOrNull!;
      expect(issues.map((i) => '${i.code} ${i.at.pointer}'), [
        'cadence.not_multiple_of /1',
        'cadence.type_mismatch /2',
        'cadence.not_multiple_of /4',
      ]);
    });

    test('the paths are relative until a reader puts them under a source', () {
      final issues = const ListOf(EvenInt()).parse([1]).issuesOrNull!;
      expect(issues.single.at.source, isNull);
      expect(
        issues.prefixed(const FieldKey('quantities')).under(IssueSource.body).single.pointer,
        '/body/quantities/0',
      );
    });

    test('a nested schema gets the same context', () {
      const context = ParseContext(coercion: Coercion.fromText);
      expect(const ListOf(EvenInt()).parse(['2', '4'], context: context).valueOrNull, [2, 4]);
    });

    test('an exception in check becomes an Unexpected issue and parse does not throw', () {
      final issue = const Throws().parse(1).issuesOrNull!.single;
      expect(issue.kind, isA<Unexpected>());
      expect((issue.kind as Unexpected).error, isA<StateError>());
    });

    test('an exception in a part does not stop the other parts', () {
      final issues = const ListOf(Throws()).parse([1, 2]).issuesOrNull!;
      expect(issues.map((i) => i.at.pointer), ['/0', '/1']);
    });
  });

  group('describe', () {
    test('gives a tree that becomes stable Data', () {
      final description = const ListOf(EvenInt()).describe();
      expect(
        Data.debug(description.toData()),
        '{"children": {"item": {"constraints": {"multipleOf": 2}, "type": "integer"}}, "type": "list"}',
      );
      expect(description.toString(), Data.debug(description.toData()));
    });

    test('leaves out the keys without a value', () {
      expect(const SchemaDescription('string').toData(), {'type': 'string'});
      expect(
        const SchemaDescription('string', description: 'Product id', examples: ['prd_1']).toData(),
        {
          'type': 'string',
          'description': 'Product id',
          'examples': ['prd_1'],
        },
      );
    });

    test('descriptions with the same Data are equal', () {
      expect(const ListOf(EvenInt()).describe(), const ListOf(EvenInt()).describe());
      expect(const ListOf(EvenInt()).describe().hashCode, const ListOf(EvenInt()).describe().hashCode);
      expect(const EvenInt().describe(), isNot(const SchemaDescription('integer')));
    });
  });

  test('a schema can be const', () {
    const schemas = [EvenInt(), ListOf(EvenInt())];
    expect(schemas, hasLength(2));
  });
}
