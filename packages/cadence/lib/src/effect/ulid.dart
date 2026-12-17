/// The ULID: an id that is unique and that sorts by time.
library;

import 'dart:math';

/// The 32 characters of the Crockford base 32 alphabet.
const _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

final _secure = Random.secure();

/// Makes a ULID of 26 characters.
///
/// The first 10 characters encode the milliseconds of [now] since the epoch. The last 16 characters encode 80
/// random bits from [random]. The default [now] is the current time, and the default [random] is
/// `Random.secure()`.
String ulid({DateTime? now, Random? random}) {
  final source = random ?? _secure;
  return _join(_timeOf((now ?? DateTime.now()).millisecondsSinceEpoch), [
    for (var i = 0; i < 16; i++) source.nextInt(32),
  ]);
}

/// Gives a function that makes ULIDs in a strict order.
///
/// A ULID of a later millisecond is a new ULID. A ULID of the same millisecond, or of an earlier millisecond, has the
/// time of the last ULID and its random part plus 1. Thus each ULID sorts after the ULID before it. Use one function
/// for each sequence, for example the effects of one request.
String Function() monotonicUlids({DateTime Function()? now, Random? random}) {
  final source = random ?? _secure;
  var last = (time: -1, digits: const <int>[]);
  return () {
    final time = (now ?? DateTime.now)().millisecondsSinceEpoch;
    last = time > last.time
        ? (time: time, digits: [for (var i = 0; i < 16; i++) source.nextInt(32)])
        : (time: last.time, digits: _next(last.digits));
    return _join(_timeOf(last.time), last.digits);
  };
}

/// Gives the 10 digits of base 32 of the milliseconds [time].
List<int> _timeOf(int time) => [for (var i = 9; i >= 0; i--) (time >> (5 * i)) & 31];

/// Gives the [digits] of base 32 plus 1. If each digit is the largest, the digits start again at 0.
List<int> _next(List<int> digits) {
  final next = [...digits];
  for (var i = next.length - 1; i >= 0; i--) {
    if (next[i] < 31) {
      next[i]++;
      return next;
    }
    next[i] = 0;
  }
  return next;
}

/// Gives the text of the [time] digits and the [random] digits.
String _join(List<int> time, List<int> random) => [...time, ...random].map((digit) => _alphabet[digit]).join();
