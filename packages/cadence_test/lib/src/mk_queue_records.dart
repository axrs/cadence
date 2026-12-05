part of 'mk_queue.dart';

/// What [MkQueue.reply] does if no answer agrees with a call.
enum MkNoMatch {
  /// Give a `Fail` with an `Unexpected` issue, as a server gives a 500. This is the default.
  ///
  /// The answer type must accept a `Fail`, for example `Checked<Product?>`. If it does not, the queue throws a
  /// `StateError`.
  fail,

  /// Throw a `StateError`.
  throwStateError,
}

/// The issue of [MkQueue.verifyAllUsed]: the mock did not give each of its answers.
///
/// The code is `cadence_test.unused_answers`, and the status is 500. The [report] comes from [MkQueue.describe].
final class UnusedAnswers extends DomainIssue {
  /// Makes the kind for [unused] uses that are left, with the [report] of the mock.
  const UnusedAnswers(this.unused, this.report);

  /// The public description of this kind.
  static const info = IssueInfo<UnusedAnswers>('cadence_test.unused_answers', status: 500);

  /// The number of uses that the answers have left.
  final int unused;

  /// The report of the mock, from [MkQueue.describe].
  final String report;

  @override
  IssueInfo<UnusedAnswers> get descriptor => info;

  @override
  Map<String, Object?> get params => {'unused': unused};
}

/// Matches a mock that gave each of its answers: its `unused` is 0.
///
/// The matcher accepts each object with `int get unused` and `String describe()`, for example [MkQueue] and the
/// `MkWire` of treble. If the match fails, the message contains the report of `describe()`.
///
/// ```dart
/// expect(store.mk, allAnswersUsed);
/// ```
const Matcher allAnswersUsed = _AllAnswersUsed();

final class _AllAnswersUsed extends Matcher {
  const _AllAnswersUsed();

  /// The `unused` and the report of [item], or `null` if [item] does not have them.
  static (int, String)? _read(Object? item) {
    try {
      // The check is structural, so the matcher also accepts a mock of treble. The `try` catches a missing member.
      // ignore: avoid-dynamic
      final dynamic mock = item;
      // ignore: avoid_dynamic_calls
      return (mock.unused as int, mock.describe() as String);
    } on Object {
      return null;
    }
  }

  @override
  bool matches(Object? item, Map<Object?, Object?> matchState) => _read(item)?.$1 == 0;

  @override
  Description describe(Description description) => description.add('a mock that gave each answer');

  @override
  Description describeMismatch(
    Object? item,
    Description mismatchDescription,
    Map<Object?, Object?> matchState,
    bool verbose,
  ) => switch (_read(item)) {
    null => mismatchDescription.add('is not a mock with unused and describe()'),
    (final unused, final report) => mismatchDescription.add('did not give $unused answers:\n$report'),
  };
}

/// One answer, with its condition and its count of uses.
final class _Conditional<A> {
  _Conditional(this.reply, this.condition, this.count);

  final MkReply<A> reply;
  final Matcher condition;

  /// The number of uses, or `null` for no limit.
  final int? count;

  int used = 0;

  bool get hasUse => count == null || used < count!;

  /// The uses that are left. An answer with no limit has one use left until a call uses it.
  int get remaining => switch (count) {
    null => used == 0 ? 1 : 0,
    final count => count - used,
  };

  String get countText => count?.toString() ?? 'any';

  String get state => switch (this) {
    _ when count == 0 => 'NEVER',
    _ when remaining == 0 => 'USED',
    _ when used == 0 => 'NOT USED',
    _ => 'PARTLY USED',
  };
}

/// A call that got an answer. `MkQueue.take` and `MkQueue.takeAll` remove it.
final class _Served<Q, A> {
  _Served(this.call);

  final Q call;

  /// The answer that the call got, or `null` if the answer is not ready yet.
  (A,)? answer;

  /// Whether the answer of the call matches [matcher]. If the matcher throws, the answer does not match.
  bool agrees(Matcher? matcher) {
    if (matcher == null) return true;
    final answer = this.answer;
    if (answer == null) return false;
    try {
      return matcher.matches(answer.$1, <Object?, Object?>{});
    } on Object {
      return false;
    }
  }
}

/// One call that the queue received, with the answer that it got.
final class _Event<Q, A> {
  const _Event(this.call, this.answer, this.problem, {this.otherwise = false});

  final Q call;

  /// The answer, or `null` if the call got no answer.
  final _Conditional<A>? answer;

  /// The reason for no answer, or `null`.
  final String? problem;

  /// Whether the call got the answer `MkQueue.otherwise`.
  final bool otherwise;
}
