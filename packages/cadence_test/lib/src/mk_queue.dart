/// The queue of answers that each recording mock of cadence uses.
library;

import 'dart:async';

import 'package:cadence/cadence.dart' show Work;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/matcher.dart';

import 'fake_unit_of_work.dart';

part 'mk_reply.dart';
part 'mk_queue_records.dart';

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
