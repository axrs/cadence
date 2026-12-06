import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

final order = <String, Object?>{
  'lines': [
    {'sku': 'A-1', 'quantity': 2},
    {'sku': 'B-2', 'quantity': 1, 'note': null},
  ],
  'customer': {'email': 'a@example.com', 'vip': true},
  'total': 12.5,
  'id': BigInt.parse('123456789012345678901234567890'),
};

void main() {
  group('isData', () {
    test('accepts a tree of scalars, lists and maps with text keys', () {
      expect(Data.isData(order), isTrue);
    });

    for (final value in [null, true, 1, 1.5, BigInt.two, '', <Object?>[], <String, Object?>{}]) {
      test('accepts the value ${value is String ? '""' : value}', () {
        expect(Data.isData(value), isTrue);
      });
    }

    test('refuses other values, also deep in the tree', () {
      expect(Data.isData(DateTime(2026)), isFalse);
      expect(Data.isData({1: 'a'}), isFalse);
      expect(
        Data.isData({
          'a': [
            {'b': Object()},
          ],
        }),
        isFalse,
      );
      expect(Data.isData(<Object?>{1}), isFalse);
    });
  });

  group('equals and hash', () {
    test('ignore the order of the keys', () {
      final a = {'x': 1, 'y': 2};
      final b = {'y': 2, 'x': 1};
      expect(Data.equals(a, b), isTrue);
      expect(Data.hash(a), Data.hash(b));
    });

    test('keep the order of the items', () {
      expect(Data.equals([1, 2], [2, 1]), isFalse);
      expect(Data.equals([1, 2], [1, 2]), isTrue);
    });

    test('compare deep values', () {
      expect(Data.equals(order, Data.canonical(order)), isTrue);
      final changed = {
        ...order,
        'customer': {'email': 'a@example.com', 'vip': false},
      };
      expect(Data.equals(order, changed), isFalse);
    });

    test('a number is equal to the same value of another type', () {
      expect(Data.equals(1, 1.0), isTrue);
      expect(Data.equals(1, BigInt.one), isTrue);
      expect(Data.equals(BigInt.from(2).pow(80), BigInt.from(2).pow(80)), isTrue);
      expect(Data.hash(1), Data.hash(1.0));
      expect(Data.hash(1), Data.hash(BigInt.one));
      expect(Data.equals(1, 1.5), isFalse);
      expect(Data.equals(1, '1'), isFalse);
    });

    test('a missing key is not a null value', () {
      expect(Data.equals({'a': null}, <String, Object?>{}), isFalse);
      expect(Data.equals({'a': null}, {'b': null}), isFalse);
    });

    test('a list is not a map, and null is not a collection', () {
      expect(Data.equals(<Object?>[], <String, Object?>{}), isFalse);
      expect(Data.equals(null, <Object?>[]), isFalse);
      expect(Data.equals(null, null), isTrue);
    });
  });

  group('debug', () {
    test('sorts the keys and quotes the text', () {
      expect(
        Data.debug(order),
        '{"customer": {"email": "a@example.com", "vip": true}, '
        '"id": 123456789012345678901234567890, '
        '"lines": [{"quantity": 2, "sku": "A-1"}, {"note": null, "quantity": 1, "sku": "B-2"}], '
        '"total": 12.5}',
      );
    });

    test('is the same for equal values', () {
      expect(Data.debug({'b': 1.0, 'a': BigInt.one}), Data.debug({'a': 1, 'b': 1}));
    });

    test('escapes quotes and backslashes', () {
      expect(Data.debug(r'say "hi" \ bye'), r'"say \"hi\" \\ bye"');
    });

    test('writes a large whole double with all its digits', () {
      expect(Data.debug(1e20), '100000000000000000000');
      expect(Data.equals(1e20, BigInt.from(10).pow(20)), isTrue);
    });

    test('shows the type of a value that is not Data', () {
      expect(Data.debug({'at': DateTime(2026)}), '{"at": <not data: DateTime>}');
    });
  });

  group('canonical', () {
    test('round-trips: the canonical form is equal to the value and has the same debug form', () {
      final canonical = Data.canonical(order);
      expect(Data.equals(canonical, order), isTrue);
      expect(Data.debug(canonical), Data.debug(order));
      expect(Data.debug(Data.canonical(canonical)), Data.debug(canonical));
    });

    test('sorts the keys of every map', () {
      final canonical =
          Data.canonical({
                'b': {'z': 1, 'y': 2},
                'a': 1,
              })!
              as Map<String, Object?>;
      expect(canonical.keys, ['a', 'b']);
      expect((canonical['b']! as Map<String, Object?>).keys, ['y', 'z']);
    });

    test('cannot be changed', () {
      final canonical = Data.canonical(order)! as Map<String, Object?>;
      expect(() => canonical['new'] = 1, throwsUnsupportedError);
      expect(() => (canonical['lines']! as List<Object?>).add(1), throwsUnsupportedError);
    });
  });

  group('withPath', () {
    test('sets a nested value and does not change the original', () {
      final changed = order.withPath(['lines', 1, 'quantity'], 5);
      expect(Data.debug(changed.withPath(['lines', 1, 'quantity'], 1)), Data.debug(order));
      expect(((changed['lines']! as List<Object?>)[1]! as Map<String, Object?>)['quantity'], 5);
      expect(((order['lines']! as List<Object?>)[1]! as Map<String, Object?>)['quantity'], 1);
    });

    test('makes the maps and lists that do not exist', () {
      final made = <String, Object?>{}.withPath(['shipping', 'address', 'postcode'], '4000');
      expect(Data.debug(made), '{"shipping": {"address": {"postcode": "4000"}}}');
      expect(Data.debug(<String, Object?>{}.withPath(['tags', 2], 'x')), '{"tags": [null, null, "x"]}');
    });

    test('replaces a value that is not a container', () {
      // The test needs the map to call `withPath` on it.
      // ignore: avoid-unnecessary-collections
      expect(Data.debug({'a': 1}.withPath(['a', 'b'], 2)), '{"a": {"b": 2}}');
    });

    test('an empty path gives the same map', () {
      expect(order.withPath([], 1), same(order));
    });

    test('an int first step is a key of the map, and does not throw', () {
      // The test needs the map to call `withPath` on it.
      // ignore: avoid-unnecessary-collections
      expect(Data.debug({'a': 1}.withPath([0, 1], 'x')), '{"0": [null, "x"], "a": 1}');
      // ignore: avoid-unnecessary-collections
      expect(Data.debug({'a': 1}.withPath([true], 'x')), '{"a": 1, "true": "x"}');
    });
  });

  group('withoutPath', () {
    test('removes a key', () {
      final changed = order.withoutPath(['customer', 'vip']);
      expect(Data.debug(changed['customer']), '{"email": "a@example.com"}');
      expect((order['customer']! as Map<String, Object?>).containsKey('vip'), isTrue);
    });

    test('removes an item from a list', () {
      final changed = order.withoutPath(['lines', 0]);
      expect(Data.debug(changed['lines']), '[{"note": null, "quantity": 1, "sku": "B-2"}]');
    });

    test('keeps the map when the path does not exist', () {
      expect(Data.equals(order.withoutPath(['missing', 'key']), order), isTrue);
      expect(Data.equals(order.withoutPath(['lines', 9]), order), isTrue);
      expect(Data.equals(order.withoutPath(['total', 'x']), order), isTrue);
    });
  });
}
