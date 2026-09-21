/// The clock of an app: the source of the current time.
library;

/// Gives the current time.
///
/// Put a `Clock` in the dependencies of the app, and do not call `DateTime.now` in a handler. Then a test can give
/// the time with `MkClock` of `cadence_test`.
abstract interface class Clock {
  /// The clock of the system. It gives the current time in UTC.
  const factory Clock.system() = _SystemClock;

  /// Gives the current time.
  DateTime now();
}

final class _SystemClock implements Clock {
  const _SystemClock();

  @override
  DateTime now() => DateTime.now().toUtc();

  @override
  String toString() => 'Clock.system';
}
