part of 'schedule.dart';

/// The slots of a schedule in a time zone: the days that agree with [matches], at each of the [times] of the day.
final class _Calendar {
  _Calendar(this.location, this.matches, this.times);

  final tz.Location location;
  final bool Function(DateTime day) matches;

  /// The hours and minutes of the day, in sequence.
  final List<(int, int)> times;

  static const _day = Duration(days: 1);
  static const _maxDays = 5 * 366;

  List<DateTime> slots(DateTime after, DateTime until, int limit) {
    final found = <DateTime>{};
    final first = _localDay(after).subtract(_day);
    var day = _localDay(until).add(_day);
    // A slot can move past midnight at a change of the clock. Thus, read one more day after the limit.
    var extra = 1;
    for (var count = 0; count < _maxDays && !day.isBefore(first); count++, day = day.subtract(_day)) {
      if (found.length >= limit && extra-- <= 0) break;
      for (final slot in _slotsOf(day)) {
        if (slot.isAfter(after) && !slot.isAfter(until)) found.add(slot);
      }
    }
    return (found.toList()..sort((a, b) => b.compareTo(a))).take(limit).toList();
  }

  DateTime? next(DateTime after) {
    var day = _localDay(after).subtract(_day);
    DateTime? best;
    for (var count = 0; count < _maxDays; count++, day = day.add(_day)) {
      for (final slot in _slotsOf(day)) {
        if (slot.isAfter(after) && (best == null || slot.isBefore(best))) best = slot;
      }
      // Read one more day after the first slot, for a slot that moved past midnight.
      if (best != null && day.isAfter(_localDay(best))) return best;
    }
    return best;
  }

  /// The date of [instant] on the clock of the zone, as a UTC date at midnight.
  DateTime _localDay(DateTime instant) {
    final ms = instant.millisecondsSinceEpoch;
    final local = DateTime.fromMillisecondsSinceEpoch(ms + _offset(ms), isUtc: true);
    return DateTime.utc(local.year, local.month, local.day);
  }

  Iterable<DateTime> _slotsOf(DateTime day) sync* {
    if (!matches(day)) return;
    for (final (hour, minute) in times) {
      yield _resolve(DateTime.utc(day.year, day.month, day.day, hour, minute));
    }
  }

  int _offset(int ms) => location.timeZone(ms).offset.inMilliseconds;

  /// Gives the instant of the time [wall] on the clock of the zone.
  ///
  /// If the time occurs two times, gives the first. If the time does not occur, gives the instant with the offset
  /// before the change, which is the same distance after the change.
  DateTime _resolve(DateTime wall) {
    final ms = wall.millisecondsSinceEpoch;
    const day = 86400000;
    final offsets = {_offset(ms - day), _offset(ms), _offset(ms + day)};
    final valid = [
      for (final offset in offsets)
        if (_offset(ms - offset) == offset) ms - offset,
    ];
    final instants = valid.isEmpty ? [for (final offset in offsets) ms - offset] : valid;
    instants.sort();
    // The set of offsets is never empty, so the list of instants is not empty.
    // ignore: avoid-unsafe-collection-methods
    return DateTime.fromMillisecondsSinceEpoch(valid.isEmpty ? instants.last : instants.first, isUtc: true);
  }
}
