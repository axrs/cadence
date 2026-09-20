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
  var time = (now ?? DateTime.now()).millisecondsSinceEpoch;
  final chars = List.filled(26, '0');
  for (var i = 9; i >= 0; i--) {
    chars[i] = _alphabet[time & 31];
    time >>= 5;
  }
  for (var i = 10; i < 26; i++) {
    chars[i] = _alphabet[source.nextInt(32)];
  }
  return chars.join();
}
