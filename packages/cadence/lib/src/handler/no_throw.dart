/// The annotation for a class that must not throw.
library;

/// Marks a class whose code must not throw.
///
/// The lints of `cadence_lints` examine a class with this annotation like a handler:
///
/// - `avoid_throw_in_handler` finds a `throw` or a `rethrow`.
/// - `avoid_null_assertion_in_handler` finds a `!` on a nullable value.
///
/// Use it on the code that a handler calls, for example a service or a mapper. Give a `Checked` for a failure.
///
/// ```dart
/// @noThrow
/// final class RefundPolicy { … }
/// ```
final class NoThrow {
  /// Makes the annotation. Use [noThrow].
  const NoThrow();
}

/// Marks a class whose code must not throw. See [NoThrow].
const noThrow = NoThrow();
