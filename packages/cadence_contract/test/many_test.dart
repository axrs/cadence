import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/rule_matchers.dart';

const fromText = ParseContext(coercion: .fromText);

const quantities = Many(Integer(min: 1, max: 99), minItems: 1, maxItems: 3);
const tags = Many(TextRule(lowerCase: true, maxLength: 5), unique: true, csv: true);
const options = Many(Flag(), uniqueBy: 'name');

/// The pointer and the code of each issue, as the body of a request shows them.
List<(String, String)> found(Checked<Object?> result) => [
  for (final issue in result.issuesOrNull!.under(.body)) (issue.pointer!, issue.code),
];

void main() {
  group('Many', () {
    test('parses each item, and the list cannot be changed', () {
      final list = quantities.parse([1, 2]).valueOrNull!;
      expect(list, [1, 2]);
      expect(() => list.add(3), throwsUnsupportedError);
    });

    test('a value that is not a list is a TypeMismatch', () {
      final issue = quantities.parse({'a': 1}).issuesOrNull!.single;
      expect(issue.kind, sameKind(const TypeMismatch(expected: .array, received: .object)));
      expect(issue.received, recorded({'a': 1}));
    });

    test('collects the issues of every item, with the index in the pointer', () {
      expect(found(quantities.parse([0, 5, 100])), [
        ('/body/0', 'cadence.too_small'),
        ('/body/2', 'cadence.too_large'),
      ]);
    });

    test('the limits of the number of items', () {
      final none = quantities.parse(<Object?>[]).issuesOrNull!.single.kind;
      expect(none, sameKind(const TooSmall(Bound(measure: .items, limit: 1))));
      final many = quantities.parse([1, 2, 3, 4]).issuesOrNull!.single.kind;
      expect(many, sameKind(const TooLarge(Bound(measure: .items, limit: 3))));
    });

    test('gives the limit issue and the issues of the items together', () {
      expect(found(quantities.parse([1, 2, 0, 4])), [('/body', 'cadence.too_large'), ('/body/2', 'cadence.too_small')]);
    });

    test('keeps the full path of a nested list', () {
      const matrix = Many(Many(Integer(max: 9)));
      expect(
        found(
          matrix.parse([
            [1],
            [2, 10],
          ]),
        ),
        [('/body/1/1', 'cadence.too_large')],
      );
    });

    test('unique compares the parsed values, and names the first equal item', () {
      final issues = tags.parse(['a', 'B', 'b', 'c', 'A']).issuesOrNull!.toList();
      expect(issues.map((i) => i.kind), [sameKind(const DuplicateItem(1)), sameKind(const DuplicateItem(0))]);
      expect(issues.map((i) => i.at), [
        const IssuePath([ItemIndex(2)]),
        const IssuePath([ItemIndex(4)]),
      ]);
      expect(issues.first.received, recorded('b'));
      expect(issues.first.params, {'index': 1});
    });

    test('unique compares lists and maps as Data', () {
      const pairs = Many(Many(Integer()), unique: true);
      expect(
        found(
          pairs.parse([
            [1, 2],
            [1, 2],
            [2, 1],
          ]),
        ),
        [('/body/1', 'cadence.duplicate_item')],
      );
    });

    test('uniqueBy compares one field, and points at the field', () {
      const lines = Many(_Raw(), uniqueBy: 'name');
      final result = lines.parse([
        {'name': 'gift', 'x': 1},
        {'name': 'wrap'},
        {'name': 'gift', 'x': 2},
        {'other': 1},
        'not an object',
      ]);
      final issue = result.issuesOrNull!.single;
      expect(issue.under(.body).pointer, '/body/2/name');
      expect(issue.params, {'index': 0, 'by': 'name'});
      expect(issue.received, recorded('gift'));
    });

    test('uniqueBy does not read two null values as duplicates', () {
      const lines = Many(_Raw(), uniqueBy: 'name');
      final result = lines.parse([
        {'name': null},
        {'name': null},
        {'name': 'gift'},
      ]);
      expect(result.issuesOrNull, isNull);
    });

    test('uniqueBy also compares an item with other issues', () {
      expect(
        found(
          options.parse([
            {'name': 'a'},
            {'name': 'a'},
          ]),
        ),
        [
          ('/body/0', 'cadence.type_mismatch'),
          ('/body/1', 'cadence.type_mismatch'),
          ('/body/1/name', 'cadence.duplicate_item'),
        ],
      );
    });

    group('csv', () {
      test('splits a text under fromText', () {
        expect(tags.parse('x,y', context: fromText).valueOrNull, ['x', 'y']);
        expect(tags.parse('', context: fromText).valueOrNull, isEmpty);
      });

      test('the items get the coercion of the list', () {
        const ids = Many(Integer(), csv: true);
        expect(ids.parse('1,2,3', context: fromText).valueOrNull, [1, 2, 3]);
        expect(ids.parse('1, 2 ,3', context: fromText).valueOrNull, [1, 2, 3], reason: 'a space after a comma');
        expect(tags.parse(['a, b'], context: fromText).valueOrNull, ['a', 'b'], reason: 'a list header');
        expect(found(ids.parse('1,x', context: fromText)), [('/body/1', 'cadence.type_mismatch')]);
      });

      test('a text is a TypeMismatch in a body', () {
        expect(tags.parse('x,y').issuesOrNull!.single.code, 'cadence.type_mismatch');
      });

      test('without csv, one text under fromText is a list with one item', () {
        const texts = Many(TextRule());
        expect(texts.parse('1,2', context: fromText).valueOrNull, ['1,2']);
        expect(texts.parse('', context: fromText).valueOrNull, isEmpty);
      });

      test('with csv, each text of a repeated parameter is split', () {
        expect(tags.parse(['x,y', 'z'], context: fromText).valueOrNull, ['x', 'y', 'z']);
        expect(tags.parse(['x,y'], context: fromText.deeper()).valueOrNull, ['x', 'y']);
      });
    });

    test('describes the item and the constraints', () {
      expect(tags.describe().toData(), {
        'type': 'list',
        'constraints': {'unique': true, 'csv': true},
        'children': {'item': const TextRule(lowerCase: true, maxLength: 5).describe().toData()},
      });
      expect(const Many(Flag(), uniqueBy: 'id', minItems: 1, description: 'Ids').describe().toData(), {
        'type': 'list',
        'constraints': {'minItems': 1, 'uniqueBy': 'id'},
        'children': {
          'item': {'type': 'boolean'},
        },
        'description': 'Ids',
      });
    });
  });

  group('a duplicate', () {
    test('of a sensitive item keeps only the length of the item', () {
      const codes = Many(SensitiveField(TextRule()), unique: true);
      final issue = codes.parse(['s3cret-code', 's3cret-code']).issuesOrNull!.single;
      expect(issue.received, isA<Redacted>().having((r) => r.length, 'length', 11));
    });

    test('of a map item is not recorded', () {
      const items = Many(ObjectRule(_readKey), unique: true);
      final issue = items
          .parse([
            {'apiKey': 'k1'},
            {'apiKey': 'k1'},
          ])
          .issuesOrNull!
          .single;
      expect(issue.received, isA<Unrecorded>());
    });

    test('of a sensitive field of uniqueBy keeps only the length of the value', () {
      const items = Many(ObjectRule(_readKey), uniqueBy: 'apiKey');
      final issue = items
          .parse([
            {'apiKey': 'k1'},
            {'apiKey': 'k1'},
          ])
          .issuesOrNull!
          .single;
      expect(issue.received, isA<Redacted>().having((r) => r.length, 'length', 2));
    });
  });
}

/// A rule that accepts each value as it is.
final class _Raw extends Schema<Object?> {
  const _Raw();

  @override
  Checked<Object?> check(ParseContext context, Object? data) => Pass(data);

  @override
  SchemaDescription describe() => const SchemaDescription('any');
}

/// Reads an item with a sensitive API key.
Checked<String> _readKey(ObjectReader f) {
  final key = f.required('apiKey', const SensitiveField(TextRule()));
  return f.build(() => key.value);
}
