/// The clock and the id generator for a test.
library;

import 'package:cadence/cadence.dart';
import 'package:matcher/expect.dart' show fail;

/// A clock for a test. The time changes only when the test calls [advance].
///
/// ```dart
/// final clock = MkClock(DateTime.utc(2026, 12, 6));
/// clock.advance(const Duration(minutes: 15));
/// ```
final class MkClock implements Clock {
  /// Makes a clock that gives [now] until the next [advance].
  MkClock(DateTime now) : _now = now;

  DateTime _now;

  @override
  DateTime now() => _now;

  /// Moves the time forward by [duration].
  ///
  /// If [duration] is negative, the test fails. A clock does not go back.
  void advance(Duration duration) {
    if (duration.isNegative) fail('MkClock.advance got $duration. Give a duration that is not negative.');
    _now = _now.add(duration);
  }

  @override
  String toString() => 'MkClock($_now)';
}

/// An id generator for a test. It gives the ids of the test in their sequence.
///
/// Thus a test knows each id before the app makes it, for example the id in a `Location` header.
///
/// ```dart
/// final ids = MkIds(['prd_1', 'prd_2']);
/// ```
final class MkIds implements IdGenerator {
  /// Makes a generator that gives each of the [ids] one time, in their sequence.
  MkIds(List<String> ids) : _ids = List.unmodifiable(ids);

  final List<String> _ids;
  var _given = 0;

  /// The number of ids that the generator gave.
  int get given => _given;

  /// The number of ids that are left.
  int get unused => _ids.length - _given;

  /// Gives the next id.
  ///
  /// If no id is left, the test fails. Give more ids to `MkIds`.
  @override
  String next() {
    if (_given == _ids.length) fail('MkIds gave all ${_ids.length} ids. Give more ids to MkIds.');
    // The check above keeps the index in the range of the list.
    // ignore: avoid-unsafe-collection-methods
    return _ids[_given++];
  }

  @override
  String toString() => 'MkIds($_given of ${_ids.length} given)';
}
