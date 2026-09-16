/// The result of an operation that can fail.
library;

import 'dart:async';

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

  /// The code of the issue for an unexpected exception.
  static const unexpectedCode = 'cadence.unexpected';

  /// Calls [body] and changes an exception into a [Fail].
  ///
  /// Use it at the edge, where code from other packages can throw. The [Fail] has one issue with the code
  /// [unexpectedCode], the exception and its stack trace.
  static Checked<T> guard<T>(T Function() body) {
    try {
      return Pass(body());
    } on Object catch (error, stackTrace) {
      return Fail(Issues.of(Issue(unexpectedCode, cause: error, stackTrace: stackTrace)));
    }
  }

  /// Calls the asynchronous [body] and changes an exception into a [Fail].
  ///
  /// [body] can throw before it returns a future, or the future can complete with an error. Both give a [Fail],
  /// as for [guard].
  static Future<Checked<T>> guardAsync<T>(Future<T> Function() body) async {
    try {
      return Pass(await body());
    } on Object catch (error, stackTrace) {
      return Fail(Issues.of(Issue(unexpectedCode, cause: error, stackTrace: stackTrace)));
    }
  }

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

  /// Changes the issues of a [Fail] with [f].
  ///
  /// A [Pass] keeps its value and does not call [f].
  Checked<T> mapIssues(Issues Function(Issues issues) f);

  /// Starts the operation [f] with the issues of a [Fail].
  ///
  /// Use it to change an expected issue into a value. A [Pass] keeps its value and does not call [f].
  ///
  /// ```dart
  /// final product = await found.recover((issues) => issues.first.code == 'cadence.not_found'
  ///     ? Pass(Product.placeholder)
  ///     : Fail(issues));
  /// ```
  Future<Checked<T>> recover(FutureOr<Checked<T>> Function(Issues issues) f);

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
  Checked<T> mapIssues(Issues Function(Issues issues) f) => this;

  @override
  Future<Checked<T>> recover(FutureOr<Checked<T>> Function(Issues issues) f) async => this;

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
  Checked<T> mapIssues(Issues Function(Issues issues) f) => Fail(f(issues));

  @override
  Future<Checked<T>> recover(FutureOr<Checked<T>> Function(Issues issues) f) async => f(issues);

  @override
  T? get valueOrNull => null;

  @override
  Issues? get issuesOrNull => issues;

  @override
  String toString() => 'Fail($issues)';
}
