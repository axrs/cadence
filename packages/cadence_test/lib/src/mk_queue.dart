/// The queue of answers that each recording mock of cadence uses.
library;

import 'dart:async';

import 'package:cadence/cadence.dart' show Work;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/matcher.dart';

import 'fake_unit_of_work.dart';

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

/// A recording mock for any dependency: the calls are [Q], and the answers are [A].
///
/// A fake gives each call to [reply]. The queue gives the first answer that agrees with the call, in the sequence
/// of [next]. This is the same rule as the `MkWire` of treble. The queue records each call that got an answer. Read
/// the recorded calls with [take] and [takeAll], in the sequence of the calls.
///
/// ```dart
/// final class MkProductStore implements ProductStore {
///   final mk = MkQueue<ProductStoreCall, Checked<Product?>>();
///
///   @override
///   Future<Checked<Product?>> findById(ProductId id) => mk.reply(FindProduct(id));
/// }
///
/// store.mk.next(MkReply.value(Pass(aProduct())), condition: isA<FindProduct>());
/// ```
final class MkQueue<Q, A> {
  /// Makes a queue with no answers.
  ///
  /// [onNoMatch] tells what [reply] does if no answer agrees with a call. If [verboseLog] is not `null`, the queue
  /// writes each step to it. The [name] is the name of the store, for example `products`, in the reports.
  ///
  /// If [otherwise] is not `null`, [reply] gives it when no answer agrees with a call. Then [onNoMatch] does not
  /// apply, and [take] sees the call.
  MkQueue({this.verboseLog, this.onNoMatch = MkNoMatch.fail, this.name, this.otherwise});

  /// The name of the store, or `null`. The reports use the type of the queue if it is `null`.
  final String? name;

  /// What [reply] does if no answer agrees with a call.
  final MkNoMatch onNoMatch;

  /// The answer if no answer agrees with a call, or `null`. It has no limit, and [unused] does not count it.
  final MkReply<A>? otherwise;

  /// The function that gets each step of the queue, one line at a time, or `null` for no log.
  ///
  /// The steps are the answers that [next] adds, the answers that each call examines, and the calls that [take]
  /// and [takeAll] read. Each line starts with the name of the queue in brackets.
  final void Function(String message)? verboseLog;

  final List<_Conditional<A>> _answers = [];
  final List<_Served<Q, A>> _served = [];
  final List<_Event<Q, A>> _history = [];

  /// The name of the queue in the report of [describe], for example `MkQueue<StoreCall, String>`.
  String get scenarioName => name ?? '$runtimeType';

  /// Adds [reply] at the end of the answers.
  ///
  /// The answer agrees with a call if the call matches [condition]. If [condition] is `null`, the answer agrees with
  /// each call. The answer agrees [count] times. If [count] is `null`, the answer agrees each time. A negative
  /// [count] is 0, so the answer never agrees.
  void next(MkReply<A> reply, {Matcher? condition, int? count = 1}) {
    final item = _Conditional(reply, condition ?? anything, count == null || count >= 0 ? count : 0);
    _answers.add(item);
    _verbose(
      () =>
          'added answer #${_answers.length}: $reply, count ${item.countText}'
          '${count != null && count < 0 ? ' (from $count)' : ''}\n'
          '  when: ${_condition(item.condition)}',
    );
  }

  /// Gives the answer for [call]: the first answer that agrees with it and that has a use left.
  ///
  /// The queue records [call] and its answer. If no answer agrees, the result depends on [onNoMatch], and [take]
  /// does not see the call. If a condition throws, its answer does not agree, and the queue tries the next answers
  /// and [otherwise]. If no answer agrees, the result names each condition that failed.
  ///
  /// If the call runs in the zone of a work that is not open, the queue uses no answer. The result is then a `Fail`
  /// with `StoreCalledOutsideWork`, or a `StateError` if [onNoMatch] is [MkNoMatch.throwStateError]. A `FakeWork` records
  /// the call.
  Future<A> reply(Q call) async {
    final number = _history.length + 1;
    _verbose(() => 'call #$number: $call');
    if (Work.current case final work? when work.state != .open) return _outside(call, work);
    final failed = <(int, Object)>[];
    if (_matching(call, failed) case final item?) {
      _verbose(
        () => '  answer #${_answers.indexOf(item) + 1} matches: ${item.reply}, used ${item.used}/${item.countText}',
      );
      return _serve(call, item.reply, _Event(call, item, null));
    }
    if (otherwise case final fallback?) {
      _verbose(() => '  no answer matches, so the queue gives otherwise: $fallback');
      return _serve(call, fallback, _Event(call, null, 'OTHERWISE $fallback', otherwise: true));
    }
    _verbose(() => '  no answer matches');
    return _unmatched(call, failed);
  }

  /// Records the [call] in a [work] that is not open, and refuses it.
  A _outside(Q call, Work<Object?> work) {
    final outside = StoreCalledOutsideWork(store: scenarioName, call: '$call', workId: work.id);
    _verbose(() => '  outside the work ${work.id}, which is ${work.state.name}');
    _history.add(_Event(call, null, 'OUTSIDE WORK ${work.id}'));
    if (work is FakeWork<Object?>) work.recordOutside(outside);
    return _refuse(StateError('The store $scenarioName got $call after the work ${work.id} closed'), outside);
  }

  /// Gives the first answer with a use whose condition matches the [call], and counts its use.
  ///
  /// Adds the number and the error of each condition that failed to [failed].
  _Conditional<A>? _matching(Q call, List<(int, Object)> failed) {
    for (final (index, item) in _answers.indexed) {
      final label = 'answer #${index + 1}';
      if (!item.hasUse) {
        _verbose(() => '  $label skipped: ${item.count == 0 ? 'count is 0' : 'used ${item.used}/${item.countText}'}');
        continue;
      }
      final (agrees, error) = _agrees(item, call);
      if (agrees) {
        item.used++;
        return item;
      }
      _verbose(() => error == null ? '  $label does not match' : '  $label condition failed: $error');
      if (error != null) failed.add((index + 1, error));
    }
    return null;
  }

  /// Gives whether the condition of the [item] matches the [call], or the error of the condition.
  (bool, Object?) _agrees(_Conditional<A> item, Q call) {
    try {
      return (item.condition.matches(call, <Object?, Object?>{}), null);
    } on Object catch (error) {
      return (false, error);
    }
  }

  /// Records the [event], and gives the answer of the [reply] to the [call].
  Future<A> _serve(Q call, MkReply<A> reply, _Event<Q, A> event) async {
    final served = _Served<Q, A>(call);
    _served.add(served);
    _history.add(event);
    final answer = await reply._answer(call);
    served.answer = (answer,);
    return answer;
  }

  /// Records a [call] that no answer matches, and refuses it with the errors of the [failed] conditions.
  A _unmatched(Q call, List<(int, Object)> failed) {
    if (failed.isEmpty) {
      _history.add(_Event(call, null, 'NO MATCH'));
      return _noMatch(call, 'No answer matches the call');
    }
    _history.add(_Event(call, null, 'CONDITION FAILED: ${[for (final (_, error) in failed) error].join('; ')}'));
    final reasons = [for (final (number, error) in failed) 'The condition of answer #$number failed: $error'];
    return _noMatch(call, 'No answer matches the call. ${reasons.join('. ')}');
  }

  /// Removes the first recorded call whose answer matches [answer], and gives the call.
  ///
  /// The matcher gets the value that the call got, for example `isA<Fail<Object?>>()`. If [answer] is `null`, the
  /// first recorded call agrees. A call whose answer is not ready yet agrees only with a `null` [answer]. If no call
  /// agrees, the result is a `Fail` with `NotFound`.
  Checked<Q> take({Matcher? answer}) {
    for (var i = 0; i < _served.length; i++) {
      // The loop keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      if (_served[i].agrees(answer)) {
        final served = _served.removeAt(i);
        _verbose(() => 'take: ${served.call}, ${_served.length} left');
        return Pass(served.call);
      }
    }
    _verbose(() => 'take: no call got an answer that is ${_condition(answer ?? anything)}, ${_served.length} left');
    return _noCall(answer);
  }

  /// Removes all recorded calls whose answers match [answer], and gives them in the sequence of the calls.
  ///
  /// If [answer] is `null`, all recorded calls agree. If no call agrees, the result is a `Fail` with `NotFound`.
  Checked<List<Q>> takeAll({Matcher? answer}) {
    final found = _served.where((served) => served.agrees(answer)).toList();
    if (found.isEmpty) {
      _verbose(() => 'takeAll: no call got an answer that is ${_condition(answer ?? anything)}');
      return _noCall(answer);
    }
    _served.removeWhere(found.contains);
    _verbose(() => 'takeAll: ${found.length} calls, ${_served.length} left');
    return Pass([for (final served in found) served.call]);
  }

  /// The number of recorded calls that [take] and [takeAll] did not remove.
  int get queries => _served.length;

  /// The number of uses that the answers have left.
  ///
  /// An answer with no limit counts as one use until a call uses it. After that, it counts as 0.
  int get unused => _answers.fold(0, (sum, item) => sum + item.remaining);

  /// Checks that the mock gave each of its answers.
  ///
  /// If an answer has a use left, the result is a `Fail` with [UnusedAnswers]. The issue has the report of
  /// [describe]. An answer with a count of 0 does not cause a failure. In a test, the matcher [allAnswersUsed] gives
  /// a clear message.
  Checked<void> verifyAllUsed() {
    final left = unused;
    if (left == 0) return .ok;
    final report = describe();
    return Fail(Issues.single(UnusedAnswers(left, report), hint: Because(report)));
  }

  /// Returns a report of the answers and the calls.
  ///
  /// Each answer has its state: `USED`, `PARTLY USED`, `NOT USED`, or `NEVER` for a count of 0. Each call has the
  /// number of its answer, or the reason for no answer.
  String describe() {
    final unusedAnswers = _answers.where((item) => item.remaining > 0).length;
    final missed = _history.where((event) => event.answer == null && !event.otherwise).length;
    return [
      '$scenarioName scenario: ${_count(_answers.length, 'answer')} ($unusedAnswers not used), '
          '${_count(_history.length, 'call')} ($missed with no match)',
      'Answers:',
      if (_answers.isEmpty) '  (none)',
      for (final (index, item) in _answers.indexed) ...[
        '  #${index + 1} [${item.state} ${item.used}/${item.countText}] ${item.reply}',
        '     when: ${_condition(item.condition)}',
      ],
      if (otherwise case final fallback?) '  otherwise: $fallback',
      'Calls:',
      if (_history.isEmpty) '  (none)',
      for (final (index, event) in _history.indexed)
        '  ${index + 1}. ${event.call ?? 'null'} -> ${switch (event.answer) {
          final item? => '#${_answers.indexOf(item) + 1}',
          null => event.problem ?? 'no answer',
        }}',
    ].join('\n');
  }

  /// Writes the report of [describe] to [log]. The default log is `print`.
  void debugPrint({void Function(String message) log = print}) => log(describe());

  A _noMatch(Q call, String reason) {
    final error = StateError('$reason: $call');
    return _refuse(error, Unexpected(error));
  }

  /// Gives a `Fail` with [kind] if [onNoMatch] is [MkNoMatch.fail] and [A] can be a `Fail`. Else throws [error].
  A _refuse(StateError error, IssueKind kind) {
    if (onNoMatch == .fail) {
      final fail = Fail<Never>(Issues.single(kind));
      if (fail is A) return fail as A;
    }
    throw error;
  }

  static Fail<Never> _noCall(Matcher? answer) => .new(
    Issues.single(
      const NotFound('call'),
      hint: Because('No recorded call got an answer that is ${_condition(answer ?? anything)}.'),
    ),
  );

  /// Writes [message] to the [verboseLog], if there is one. The queue calls [message] only if there is a log.
  void _verbose(String Function() message) {
    final log = verboseLog;
    if (log == null) return;
    for (final line in message().split('\n')) {
      log('[$scenarioName] $line');
    }
  }

  static String _count(int count, String one) => '$count ${count == 1 ? one : '${one}s'}';

  static String _condition(Matcher matcher) {
    try {
      // A `StringDescription` gives the text of its description.
      // ignore: avoid-default-tostring
      return matcher.describe(StringDescription()).toString();
    } on Object catch (error) {
      return '<the condition cannot be described: $error>';
    }
  }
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
