import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/rule_matchers.dart';

const metadata = MapOf(
  TextRule(maxLength: 5),
  maxKeys: 3,
  key: TextRule(pattern: r'^[a-z][a-z0-9_]{0,39}$', patternName: 'metadata_key'),
);

/// The pointer, the code and the params of each issue, as the body of a request shows them.
List<(String, String, Map<String, Object?>)> found(Checked<Object?> result) => [
  for (final issue in result.issuesOrNull!.prefixed(const FieldKey('metadata')).under(.body))
    (issue.pointer!, issue.code, issue.params),
];

void main() {
  group('MapOf', () {
    test('parses each value, and the map cannot be changed', () {
      final map = metadata.parse({'campaign': 'xmas', 'ref': 'a1'}).valueOrNull!;
      expect(map, {'campaign': 'xmas', 'ref': 'a1'});
      expect(() => map['x'] = 'y', throwsUnsupportedError);
    });

    test('a value that is not an object is a TypeMismatch', () {
      final issue = metadata.parse(['a']).issuesOrNull!.single;
      expect(issue.kind, sameKind(const TypeMismatch(expected: .object, received: .array)));
      expect(issue.received, recorded(['a']));
    });

    test('an issue of a key points at the key, with key: true', () {
      final (pointer, code, params) = found(metadata.parse({'Campaign': 'x'})).single;
      expect((pointer, code), ('/body/metadata/Campaign', 'cadence.invalid_format'));
      expect(params, {'format': 'pattern', 'name': 'metadata_key', 'key': true});
    });

    test('collects the issues of every key and value', () {
      expect(found(metadata.parse({'Bad': 'toolong', 'ok': 'fine', 'also': 'toolong'})).map((f) => (f.$1, f.$2)), [
        ('/body/metadata/Bad', 'cadence.invalid_format'),
        ('/body/metadata/Bad', 'cadence.too_large'),
        ('/body/metadata/also', 'cadence.too_large'),
      ]);
    });

    test('an issue of a value does not have key: true', () {
      final issue = metadata.parse({'ok': 'toolong'}).issuesOrNull!.single;
      expect(issue.atKey, isFalse);
      expect(issue.params, isNot(contains('key')));
    });

    test('the limit of the number of keys', () {
      final issue = metadata.parse({'a': '', 'b': '', 'c': '', 'd': ''}).issuesOrNull!.single;
      expect(issue.kind, sameKind(const TooLarge(Bound(measure: .items, limit: 3))));
      expect(issue.at, IssuePath.root);
    });

    test('the result has the parsed keys', () {
      const lower = MapOf(Integer(), key: TextRule(trim: true, lowerCase: true));
      expect(lower.parse({' SKU ': 1}).valueOrNull, {'sku': 1});
    });

    test('two keys that parse to the same key are Inconsistent', () {
      const lower = MapOf(Integer(), key: TextRule(lowerCase: true));
      final issue = lower.parse({'sku': 1, 'SKU': 2}).issuesOrNull!.single;
      expect(issue.kind, sameKind(const Inconsistent(['sku', 'SKU'], MapOf.uniqueKeys)));
      expect(issue.at, const IssuePath([FieldKey('SKU')]));
      expect(issue.params, containsPair('key', true));
      expect(issue.received, recorded('SKU'));
    });

    test('a value can be a nested rule, with the full path', () {
      const prices = MapOf(Many(Integer(min: 0)));
      expect(
        found(
          prices.parse({
            'AU': [1, -1],
          }),
        ).map((f) => f.$1),
        ['/body/metadata/AU/1'],
      );
    });

    test('a value gets the coercion of the map', () {
      const counts = MapOf(Integer());
      expect(counts.parse({'a': '7'}, context: const ParseContext(coercion: .fromText)).valueOrNull, {'a': 7});
      expect(counts.parse({'a': '7'}).issuesOrNull!.single.code, 'cadence.type_mismatch');
    });

    test('an empty text is an empty map under fromText only, as the XML codec gives for {}', () {
      const counts = MapOf(Integer());
      expect(counts.parse('', context: const ParseContext(coercion: .fromText)).valueOrNull, <String, int>{});
      expect(counts.parse('').issuesOrNull!.single.code, 'cadence.type_mismatch');
      expect(counts.parse('x', context: const ParseContext(coercion: .fromText)).isFail, isTrue);
    });

    test('describes the value, the key and the limit', () {
      expect(const MapOf(Flag(), key: Uuid(), maxKeys: 2, description: 'Flags').describe().toData(), {
        'type': 'map',
        'constraints': {'maxKeys': 2},
        'children': {
          'value': {'type': 'boolean'},
          'key': const Uuid().describe().toData(),
        },
        'description': 'Flags',
      });
      expect(const MapOf(Flag()).describe().toData(), {
        'type': 'map',
        'children': {
          'value': {'type': 'boolean'},
        },
      });
    });
  });

  group('Issue.atKey', () {
    final keyed = Issue(const Required(), at: IssuePath.body / 'k', received: const Recorded('v')).keyed();

    test('stays after a copy', () {
      expect(keyed.under(.query).atKey, isTrue);
      expect(keyed.prefixed(const FieldKey('m')).atKey, isTrue);
      expect(keyed.rehome(IssuePath.body / 'x').atKey, isTrue);
      expect(keyed.redacted().atKey, isTrue);
      expect(keyed.withReceived(const Unrecorded()).atKey, isTrue);
    });

    test('a problem shows key: true in the params', () {
      expect(Problem.issueToData(keyed)['params'], {'key': true});
    });

    test('withReceived keeps the causes, unless you give other causes', () {
      final causes = Issues.single(const Required());
      final issue = Issue(const NoVariantMatched(), causes: causes);
      expect(issue.withReceived(const Unrecorded()).causes, same(causes));
      final other = Issues.single(const Required(), at: IssuePath.body / 'x');
      expect(issue.withReceived(const Unrecorded(), causes: other).causes, same(other));
    });
  });
}
