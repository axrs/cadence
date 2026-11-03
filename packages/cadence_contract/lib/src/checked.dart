/// The result of an operation that can fail.
library;

import 'dart:async';

import 'issue.dart';
import 'issue_kind.dart';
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

  /// Calls [body] and changes an exception into a [Fail].
  ///
  /// Use it at the edge, where code from other packages can throw. The [Fail] has one issue of the kind
  /// [Unexpected], with the exception and its stack trace.
  static Checked<T> guard<T>(T Function() body) {
    try {
      return Pass(body());
    } on Object catch (error, stackTrace) {
      return Fail(Issues.of(Issue(Unexpected(error, stackTrace))));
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
      return Fail(Issues.of(Issue(Unexpected(error, stackTrace))));
    }
  }

  /// Combines two results into one result with both values.
  ///
  /// If one or both results are a [Fail], the result is a [Fail] with all of their issues: the issues of [a] first.
  static Checked<(A, B)> both<A, B>(Checked<A> a, Checked<B> b) => switch ((a, b)) {
    (Pass(value: final x), Pass(value: final y)) => Pass((x, y)),
    _ => Fail(_issuesOf([a, b])),
  };

  /// Combines results into one result with all values, in the same order.
  ///
  /// The function reads all [items]. If one or more items are a [Fail], the result is a [Fail] with all of their
  /// issues, in the order of the items. If there are no items, the result is a [Pass] with an empty list.
  static Checked<List<T>> all<T>(Iterable<Checked<T>> items) {
    final list = items.toList();
    if (list.any((item) => item.isFail)) return Fail(_issuesOf(list));
    return Pass([for (final item in list) (item as Pass<T>).value]);
  }

  /// Combines checks that have no useful value, for example gates or rules.
  ///
  /// The function reads all [checks]. If one or more checks are a [Fail], the result is a [Fail] with all of their
  /// issues. Otherwise the result is [ok]. Use [all] if you need the values.
  static Checked<void> every(Iterable<Checked<Object?>> checks) {
    final list = checks.toList();
    return list.any((check) => check.isFail) ? Fail(_issuesOf(list)) : ok;
  }

  /// Returns the issues of all failed results in [items], in order. There must be one failed result or more.
  static Issues _issuesOf(List<Checked<Object?>> items) =>
      items.whereType<Fail<Object?>>().map((f) => f.issues).reduce((a, b) => a + b);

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

  /// Starts the next operation [f] with the value of a [Pass].
  ///
  /// [f] can be asynchronous. A [Fail] keeps its issues and does not call [f]. Use [andThen] if [f] is synchronous.
  Future<Checked<R>> flatMap<R>(FutureOr<Checked<R>> Function(T value) f);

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
  Future<Checked<R>> flatMap<R>(FutureOr<Checked<R>> Function(T value) f) async => f(value);

  @override
  Checked<T> mapIssues(Issues Function(Issues issues) f) => this;

  @override
  Future<Checked<T>> recover(FutureOr<Checked<T>> Function(Issues issues) f) async => this;

  @override
  // A `Pass` always has its value.
  // ignore: match-getter-setter-field-names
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
  Future<Checked<R>> flatMap<R>(FutureOr<Checked<R>> Function(T value) f) async => Fail(issues);

  @override
  Checked<T> mapIssues(Issues Function(Issues issues) f) => Fail(f(issues));

  @override
  Future<Checked<T>> recover(FutureOr<Checked<T>> Function(Issues issues) f) async => f(issues);

  @override
  T? get valueOrNull => null;

  @override
  // A `Fail` always has its issues.
  // ignore: match-getter-setter-field-names
  Issues? get issuesOrNull => issues;

  @override
  String toString() => 'Fail($issues)';
}

/// The [Checked] operations on a future result.
///
/// These methods remove the inner `await` from a chain. Each method waits for the result and then does the same
/// operation as the [Checked] method.
///
/// ```dart
/// final product = await store
///     .findById(id)
///     .andThen((row) => row == null ? notFound : Pass(row))
///     .map(toOutgoing);
/// ```
extension FutureChecked<T> on Future<Checked<T>> {
  /// Waits for the result and changes the value of a [Pass] with [f].
  ///
  /// See [Checked.map].
  Future<Checked<R>> map<R>(R Function(T value) f) async => (await this).map(f);

  /// Waits for the result and starts the synchronous operation [f].
  ///
  /// See [Checked.andThen].
  Future<Checked<R>> andThen<R>(Checked<R> Function(T value) f) async => (await this).andThen(f);

  /// Waits for the result and starts the operation [f].
  ///
  /// See [Checked.flatMap].
  Future<Checked<R>> flatMap<R>(FutureOr<Checked<R>> Function(T value) f) async => (await this).flatMap(f);

  /// Waits for the result and changes the issues of a [Fail] with [f].
  ///
  /// See [Checked.mapIssues].
  Future<Checked<T>> mapIssues(Issues Function(Issues issues) f) async => (await this).mapIssues(f);

  /// Waits for the result and starts the operation [f] with the issues.
  ///
  /// See [Checked.recover].
  Future<Checked<T>> recover(FutureOr<Checked<T>> Function(Issues issues) f) async => (await this).recover(f);

  /// Waits for the result and gives the value of a [Pass], or [fallback] for a [Fail].
  ///
  /// See [Checked.valueOr].
  Future<T> valueOr(T fallback) async => (await this).valueOr(fallback);

  /// Waits for the result and calls [pass] or [fail].
  ///
  /// See [Checked.fold].
  Future<R> fold<R>({required R Function(T value) pass, required R Function(Issues issues) fail}) async =>
      (await this).fold(pass: pass, fail: fail);
}
