import 'dart:math';

import 'package:cadence/src/rate_limit/expiry_queue.dart';
import 'package:test/test.dart';

final t0 = DateTime.utc(2026, 12, 13);

DateTime at(int seconds) => t0.add(Duration(seconds: seconds));

/// A queue of 20,000 puts of 2,000 random keys, and a model of the last time of each key.
(ExpiryQueue, Map<String, int>) randomQueue() {
  final random = Random(18);
  final queue = ExpiryQueue();
  final model = <String, int>{};
  for (var step = 0; step < 20000; step++) {
    final key = 'k${random.nextInt(2000)}';
    final time = random.nextInt(100000);
    queue.put(key, at(time));
    model[key] = time;
  }
  return (queue, model);
}

void main() {
  group('takeBefore', () {
    late ExpiryQueue queue;
    setUp(() {
      queue = ExpiryQueue()
        ..put('c', at(30))
        ..put('a', at(10))
        ..put('b', at(20));
    });

    test('does not give a key at its time, because a key ends after its time', () {
      expect(queue.takeBefore(at(10)), isEmpty);
    });

    test('gives the keys that ended, earliest first, and removes them', () {
      expect(queue.takeBefore(at(25)), ['a', 'b']);
      expect(queue.length, 1);
    });

    test('gives the last key, and the queue is empty', () {
      queue.takeBefore(at(25));
      expect(queue.takeBefore(at(99)), ['c']);
      expect(queue.length, 0);
    });
  });

  test('put replaces the time of a key, to a later or an earlier time', () {
    final queue = ExpiryQueue()
      ..put('a', at(10))
      ..put('b', at(20))
      ..put('a', at(30))
      ..put('b', at(5));
    expect(queue.length, 2);
    expect(queue.takeBefore(at(25)), ['b']);
    expect(queue.takeBefore(at(31)), ['a']);
  });

  group('many keys with random times', () {
    late ExpiryQueue queue;
    late Map<String, int> model;
    setUp(() => (queue, model) = randomQueue());

    test('have one entry for each key', () {
      expect(queue.length, model.length);
    });

    for (final limit in [0, 1000, 50000, 99999, 100000]) {
      test('come out before $limit in the sequence of a sorted model', () {
        final ended = model.entries.where((entry) => entry.value < limit).toList()
          ..sort((a, b) => a.value.compareTo(b.value));
        final taken = queue.takeBefore(at(limit));
        expect(taken.map((key) => model[key]), ended.map((entry) => entry.value));
        expect(taken.toSet(), ended.map((entry) => entry.key).toSet());
        expect(queue.length, model.length - ended.length);
      });
    }
  });

  test('clear removes each key', () {
    final queue = ExpiryQueue()..put('a', at(1));
    queue.clear();
    expect(queue.length, 0);
    expect(queue.takeBefore(at(99)), isEmpty);
  });
}
