/// The result of an operation that can fail.
library;

import 'issues.dart';

/// The result of an operation that can fail.
///
/// A result is a [Pass] with a value or a [Fail] with [Issues].
/// cadence returns a result where other libraries throw an exception.
///
/// ```dart
/// final message = switch (checked) {
///   Pass(:final value) => 'Found $value',
///   Fail(:final issues) => 'Issues: ${issues.length}',
/// };
/// ```
sealed class Checked<T> {
  /// Makes a result.
  const Checked();

  /// A passed result without a value.
  ///
  /// Use it for a check that has no value, for example a gate or a rule: `=> Checked.ok`.
  static const Checked<void> ok = Pass<void>(null);

  /// Calls [pass] with the value or [fail] with the issues.
  ///
  /// Returns the value that the called function returns.
  R fold<R>({required R Function(T value) pass, required R Function(Issues issues) fail});

  /// Changes the value of a [Pass] with [f].
  ///
  /// A [Fail] keeps its issues and does not call [f].
  Checked<R> map<R>(R Function(T value) f);

  /// Starts the next operation [f] with the value of a [Pass].
  ///
  /// A [Fail] keeps its issues and does not call [f].
  Checked<R> andThen<R>(Checked<R> Function(T value) f);

  /// The value of a [Pass], or `null` for a [Fail].
  T? get valueOrNull;

  /// The issues of a [Fail], or `null` for a [Pass].
  Issues? get issuesOrNull;

  /// Whether this result is a [Pass].
  bool get isPass => this is Pass<T>;

  /// Whether this result is a [Fail].
  bool get isFail => this is Fail<T>;

  /// The value of a [Pass], or [fallback] for a [Fail].
  ///
  /// Use it when `null` is a correct value of [T], or to give a default value.
  T valueOr(T fallback) => switch (this) {
    Pass(:final value) => value,
    Fail() => fallback,
  };
}

/// A [Checked] that has a value.
final class Pass<T> extends Checked<T> {
  /// Makes a result with [value].
  const Pass(this.value);

  /// The value of the operation.
  final T value;

  @override
  R fold<R>({required R Function(T value) pass, required R Function(Issues issues) fail}) => pass(value);

  @override
  Checked<R> map<R>(R Function(T value) f) => Pass(f(value));

  @override
  Checked<R> andThen<R>(Checked<R> Function(T value) f) => f(value);

  @override
  T? get valueOrNull => value;

  @override
  Issues? get issuesOrNull => null;

  @override
  String toString() => 'Pass($value)';
}

/// A [Checked] that has issues.
final class Fail<T> extends Checked<T> {
  /// Makes a result with [issues].
  const Fail(this.issues);

  /// The problems that the operation found. There is always one issue or more.
  final Issues issues;

  @override
  R fold<R>({required R Function(T value) pass, required R Function(Issues issues) fail}) => fail(issues);

  @override
  Checked<R> map<R>(R Function(T value) f) => Fail(issues);

  @override
  Checked<R> andThen<R>(Checked<R> Function(T value) f) => Fail(issues);

  @override
  T? get valueOrNull => null;

  @override
  Issues? get issuesOrNull => issues;

  @override
  String toString() => 'Fail($issues)';
}
