/// The queue of answers that each recording mock of cadence uses.
library;

import 'dart:async';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/matcher.dart';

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
/// More kinds of answer come later. For now, an answer is a fixed value.
sealed class MkReply<A> {
  const MkReply();

  /// An answer that gives [value].
  const factory MkReply.value(A value) = _ValueReply<A>;

  FutureOr<A> _answer(Object? call);
}

final class _ValueReply<A> extends MkReply<A> {
  const _ValueReply(this.value);

  final A value;

  @override
  A _answer(Object? call) => value;

  @override
  String toString() => 'value($value)';
}

/// A recording mock for any dependency: the calls are [Q], and the answers are [A].
///
/// A fake gives each call to [reply]. The queue gives the first answer that agrees with the call, in the sequence
/// of [next]. This is the same rule as the `MkWire` of treble.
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
  /// Makes a queue with no answers. [onNoMatch] tells what [reply] does if no answer agrees with a call.
  MkQueue({this.onNoMatch = MkNoMatch.fail});

  /// What [reply] does if no answer agrees with a call.
  final MkNoMatch onNoMatch;

  final List<_Conditional<A>> _answers = [];

  /// Adds [reply] at the end of the answers.
  ///
  /// The answer agrees with a call if the call matches [condition]. If [condition] is `null`, the answer agrees with
  /// each call. The answer agrees [count] times. If [count] is `null`, the answer agrees each time. A negative
  /// [count] is 0, so the answer never agrees.
  void next(MkReply<A> reply, {Matcher? condition, int? count = 1}) {
    _answers.add(_Conditional(reply, condition ?? anything, count == null || count >= 0 ? count : 0));
  }

  /// Gives the answer for [call]: the first answer that agrees with it and that has a use left.
  ///
  /// If no answer agrees, the result depends on [onNoMatch]. If a condition throws, the result is the same as for
  /// no match.
  Future<A> reply(Q call) async {
    for (final (index, item) in _answers.indexed) {
      if (!item.hasUse) continue;
      final bool agrees;
      try {
        agrees = item.condition.matches(call, <Object?, Object?>{});
      } on Object catch (error) {
        return _noMatch(call, 'The condition of answer #${index + 1} failed: $error');
      }
      if (!agrees) continue;
      item.used++;
      return item.reply._answer(call);
    }
    return _noMatch(call, 'No answer matches the call');
  }

  A _noMatch(Q call, String reason) {
    final error = StateError('$reason: $call');
    if (onNoMatch == MkNoMatch.fail) {
      final fail = Fail<Never>(Issues.single(Unexpected(error)));
      if (fail is A) return fail as A;
    }
    throw error;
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
}
