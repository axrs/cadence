/// The conformance suite of the filters of a store.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart' show group, setUpAll, tearDownAll, test;

/// A row that the filter suite selects.
typedef FilterRow = ({String id, String status, int priceMinor, String name, String? note, List<String> tags});

/// The rows that a store holds in the filter suite.
///
/// A store maps the filter fields to the columns of a row:
///
/// - `status`: the column `status`.
/// - `price`: the column `priceMinor`. A filter value is a money text, for example `'1.50'` gives `150`.
/// - `name`: the column `name`.
/// - `note`: the column `note`, which can be `null`.
/// - `tag`: the array column `tags`.
const List<FilterRow> filterRows = [
  (id: 'a', status: 'draft', priceMinor: 150, name: '50% off', note: null, tags: ['red']),
  (id: 'b', status: 'published', priceMinor: 999, name: '50 percent', note: 'n', tags: ['red', 'blue']),
  (id: 'c', status: 'published', priceMinor: 2000, name: 'Other', note: null, tags: []),
];

/// A store with filters in a conformance test. The store holds [filterRows].
abstract interface class FilterUnderTest {
  /// Returns the ids of the rows that [filters] select, in the sequence of the id.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<List<String>>> idsOf(Map<String, Filter<Object?>?> filters);

  /// Removes the rows of the store after the suite.
  Future<void> close();
}

/// Runs the conformance suite on a store that [build] makes. The suite calls [build] one time, before its first
/// test, because the tests only read.
///
/// Each store must select the same rows for each filter. The suite checks these points:
///
/// - Each operator selects the rows of its condition, and the conditions of two fields both apply.
/// - A value of an enum is the name of the value.
/// - A prefix keeps the case of the letters, and a character of `LIKE` is text.
/// - An array column contains a value, does not contain it, or contains one of the values.
///
/// ```dart
/// runFilterConformance('PgFilter', () => PgFilterUnderTest.of(pool));
/// ```
void runFilterConformance(String name, Future<FilterUnderTest> Function() build) {
  group('$name filter conformance', () {
    late FilterUnderTest underTest;

    setUpAll(() async => underTest = await build());
    tearDownAll(() => underTest.close());

    for (final (behaviour, filters, ids) in _cases) {
      test(behaviour, () async {
        final found = await underTest.idsOf(filters);

        expect(found.valueOrNull, ids, reason: '${found.issuesOrNull ?? 'no issues'}');
      });
    }
  });
}

enum _Status { draft, published }

Filter<V> _where<V>(FilterOp op, List<V> values, {bool? exists}) => .new([Condition(op, values, exists: exists)]);

/// The behaviour, the filters and the ids that the filters select, for each test.
// The records of the list need the type: the maps of the filters cannot infer it.
// ignore: avoid-inferrable-type-arguments
final _cases = <(String, Map<String, Filter<Object?>?>, List<String>)>[
  ('no filter selects each row', {}, ['a', 'b', 'c']),
  ('a field with no filter selects each row', {'status': null}, ['a', 'b', 'c']),
  (
    'the conditions of two fields both apply',
    {
      'status': _where(.eq, [_Status.published]),
      'price': _where(.lt, ['10']),
    },
    ['b'],
  ),
  (
    'in selects the rows with one of the values',
    {
      'status': _where(.in_, [_Status.draft, _Status.published]),
    },
    ['a', 'b', 'c'],
  ),
  (
    'two conditions on one field both apply',
    {
      'price': const Filter([
        Condition(.gte, ['1.50']),
        Condition(.lt, ['10']),
      ]),
    },
    ['a', 'b'],
  ),
  (
    'a prefix selects the start of the text',
    {
      'name': _where(.prefix, ['50%']),
    },
    ['a'],
  ),
  (
    'a prefix keeps the case of the letters',
    {
      'name': _where(.prefix, ['other']),
    },
    [],
  ),
  (
    'a prefix with the same case selects the row',
    {
      'name': _where(.prefix, ['Oth']),
    },
    ['c'],
  ),
  (
    'a LIKE character in a prefix is text',
    {
      'name': _where(.prefix, ['50_']),
    },
    [],
  ),
  ('exists false selects the rows with no value', {'note': _where<String>(.exists, [], exists: false)}, ['a', 'c']),
  ('exists true selects the rows with a value', {'note': _where<String>(.exists, [], exists: true)}, ['b']),
  (
    'eq on an array column selects the rows that contain the value',
    {
      'tag': _where(.eq, ['blue']),
    },
    ['b'],
  ),
  (
    'ne on an array column selects the rows that do not contain the value',
    {
      'tag': _where(.ne, ['blue']),
    },
    ['a', 'c'],
  ),
  (
    'in on an array column selects the rows that contain one of the values',
    {
      'tag': _where(.in_, ['blue', 'green']),
    },
    ['b'],
  ),
];
