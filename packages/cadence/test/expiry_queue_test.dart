import 'dart:math';

import 'package:cadence/src/rate_limit/expiry_queue.dart';
import 'package:test/test.dart';

final t0 = DateTime.utc(2026, 12, 13);

DateTime at(int seconds) => t0.add(Duration(seconds: seconds));

void main() {
  test('takeBefore gives the keys that ended, earliest first, and removes them', () {
    final queue = ExpiryQueue()
      ..put('c', at(30))
      ..put('a', at(10))
      ..put('b', at(20));
    expect(queue.takeBefore(at(10)), isEmpty, reason: 'a key ends after its time, not at it');
    expect(queue.takeBefore(at(25)), ['a', 'b']);
    expect(queue.length, 1);
    expect(queue.takeBefore(at(99)), ['c']);
    expect(queue.length, 0);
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

  test('many keys with random times come out in the sequence of a sorted model', () {
    final random = Random(18);
    final queue = ExpiryQueue();
    final model = <String, int>{};
    for (var step = 0; step < 20000; step++) {
      final key = 'k${random.nextInt(2000)}';
      final time = random.nextInt(100000);
      queue.put(key, at(time));
      model[key] = time;
    }
    expect(queue.length, model.length);
    for (final limit in [0, 1000, 50000, 99999, 100000]) {
      final ended = model.entries.where((entry) => entry.value < limit).toList()
        ..sort((a, b) => a.value.compareTo(b.value));
      final taken = queue.takeBefore(at(limit));
      expect([for (final key in taken) model[key]], [for (final entry in ended) entry.value]);
      expect(taken.toSet(), {for (final entry in ended) entry.key});
      for (final entry in ended) {
        model.remove(entry.key);
      }
      expect(queue.length, model.length);
    }
  });

  test('clear removes each key', () {
    final queue = ExpiryQueue()..put('a', at(1));
    queue.clear();
    expect(queue.length, 0);
    expect(queue.takeBefore(at(99)), isEmpty);
  });
}
