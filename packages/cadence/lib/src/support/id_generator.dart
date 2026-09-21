/// The id generator of an app: the source of new ids.
library;

import '../effect/ulid.dart';
import 'clock.dart';

/// Makes new ids.
///
/// Put an `IdGenerator` in the dependencies of the app. Then a test can give the ids with `MkIds` of
/// `cadence_test`, and can know the `Location` of a new resource.
abstract interface class IdGenerator {
  /// A generator that makes a ULID for each call: 26 characters that sort by the time of the [clock].
  const factory IdGenerator.ulid({Clock clock}) = _UlidGenerator;

  /// Makes a new id. Each call gives a different id.
  String next();
}

final class _UlidGenerator implements IdGenerator {
  const _UlidGenerator({this.clock = const Clock.system()});

  final Clock clock;

  @override
  String next() => ulid(now: clock.now());

  @override
  String toString() => 'IdGenerator.ulid($clock)';
}
