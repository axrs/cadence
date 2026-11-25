import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/colliding_texts.dart';

void main() {
  final colliding = collidingTexts(8192);

  group('SeededHash', () {
    test('the texts of the test have one hashCode in the VM, but many seeded hashes', () {
      final seeded = colliding.map(SeededHash.text).toSet();

      expect(colliding.map((text) => text.hashCode).toSet(), hasLength(1));
      expect(seeded.length, greaterThan(8000));
    });

    test('equal texts have the same hash, and the hash changes with the text', () {
      expect(
        SeededHash.text('name'),
        SeededHash.text(
          'na'
          'me',
        ),
      );
      expect(SeededHash.text(''), isNot(SeededHash.text('a')));
      expect(SeededHash.text('ab'), isNot(SeededHash.text('ba')));
    });

    test('the hash of Data agrees with Data.equals', () {
      const pairs = <(Object?, Object?)>[
        (1, 1.0),
        ({'a': 1, 'b': 'x'}, {'b': 'x', 'a': 1.0}),
        ([1, 'a', null], [1.0, 'a', null]),
      ];
      for (final (left, right) in pairs) {
        expect((Data.equals(left, right), SeededHash.data(left)), (true, SeededHash.data(right)));
      }
      expect(SeededHash.data(BigInt.one), SeededHash.data(1));
    });

    test('a text map and a text set keep the order of the keys', () {
      final map = SeededHash.textMap<int>()..addAll({'b': 1, 'a': 2});
      final set = SeededHash.textSet()..addAll(['b', 'a', 'b']);

      expect(map.keys, ['b', 'a']);
      expect(set, ['b', 'a']);
    });

    test('a data map compares the keys as Data', () {
      final map = SeededHash.dataMap<int>()..[1] = 1;

      expect((map[1.0], map[BigInt.one], map['1']), (1, 1, null));
    });
  });

  group('Many with texts that have one hashCode', () {
    // Before the seeded hash, 5,000 of these items took more than 1 s, and the time grew with the square of the count.
    test('unique reads 8,192 items in less than 1 s', () {
      final watch = Stopwatch()..start();
      final result = const Many(TextRule(), unique: true).parse(colliding);

      expect(result.valueOrNull, hasLength(8192));
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    });

    test('uniqueBy reads 8,192 items in less than 1 s, and finds a duplicate', () {
      final items = [
        for (final text in colliding) {'name': text},
        {'name': colliding.first},
      ];
      final watch = Stopwatch()..start();
      final issue = const Many(MapOf(TextRule()), uniqueBy: 'name').parse(items).issuesOrNull?.single;

      expect(issue?.code, 'cadence.duplicate_item');
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    });
  });
}
