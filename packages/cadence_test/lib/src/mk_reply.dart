part of 'mk_queue.dart';

/// An answer that a mock gives to a call.
///
/// Make an answer with a constructor or a static method:
///
/// - [MkReply.value]: a fixed value.
/// - [MkReply.pass] and [MkReply.fail]: a `Pass` or a `Fail`, for an answer type `Checked<T>`.
/// - [MkReply.later]: a value after a delay, for a test of latency or of a deadline.
/// - [MkReply.compute]: a value that a function makes from the call.
/// - [MkReply.throws]: an exception. Use it only to test the safety net.
sealed class MkReply<A> {
  const MkReply();

  /// An answer that gives [value].
  const factory MkReply.value(A value) = _ValueReply<A>;

  /// An answer that gives [value] after [delay].
  const factory MkReply.later(Duration delay, A value) = _LaterReply<A>;

  /// An answer that gives the result of [compute]. The function gets the call.
  const factory MkReply.compute(FutureOr<A> Function(Object? call) compute) = _ComputeReply<A>;

  /// An answer that throws [error].
  ///
  /// Use it only to test the safety net. A real dependency returns a failure as a value, and does not throw.
  const factory MkReply.throws(Object error) = _ThrowsReply<A>;

  /// An answer that gives `Pass(value)`, for an answer type `Checked<T>`.
  ///
  /// This method is static, because a constructor cannot find `T` in the answer type. Dart finds `T` from the
  /// queue: `mk.next(MkReply.pass(product))`.
  static MkReply<Checked<T>> pass<T>(T value) => _ValueReply(Pass(value), label: 'pass($value)');

  /// An answer that gives a `Fail` with one issue of the [kind], for an answer type `Checked<T>`.
  ///
  /// The [source] and the [at] path go into the issue.
  static MkReply<Checked<T>> fail<T>(IssueKind kind, {IssueSource? source, IssuePath at = .root}) => _ValueReply(
    Fail(Issues.single(kind, source: source, at: at)),
    label: 'fail(${kind.code})',
  );

  FutureOr<A> _answer(Object? call);

  @override
  // The declaration tells DCM that each subclass gives a text. It is not a new implementation.
  // ignore: avoid-unnecessary-overrides
  String toString();
}

final class _ValueReply<A> extends MkReply<A> {
  const _ValueReply(this.value, {this.label});

  final A value;
  final String? label;

  @override
  A _answer(Object? call) => value;

  @override
  String toString() => label ?? 'value($value)';
}

final class _LaterReply<A> extends MkReply<A> {
  const _LaterReply(this.delay, this.value);

  final Duration delay;
  final A value;

  @override
  Future<A> _answer(Object? call) => .delayed(delay, () => value);

  @override
  String toString() => 'later(${delay.inMilliseconds} ms, $value)';
}

final class _ComputeReply<A> extends MkReply<A> {
  const _ComputeReply(this.compute);

  final FutureOr<A> Function(Object? call) compute;

  @override
  FutureOr<A> _answer(Object? call) => compute(call);

  @override
  String toString() => 'compute';
}

final class _ThrowsReply<A> extends MkReply<A> {
  const _ThrowsReply(this.error);

  final Object error;

  @override
  Future<A> _answer(Object? call) => .error(error);

  @override
  String toString() => 'throws(${error.runtimeType})';
}
