/// The matchers for the effects of a response.
library;

import 'package:cadence/cadence.dart';
import 'package:matcher/matcher.dart';

import 'mk_response.dart';

/// Matches a `SettledEffect` whose effect is an [E], with the [delivery], the [eager] flag and the [status].
///
/// Each parameter is a value or a matcher. A `null` parameter matches each value. Add a check of the effect
/// with `having`:
///
/// ```dart
/// expect(res.effects, [
///   isRecordedEffect<ProductCreated>(delivery: EffectDelivery.outbox, eager: true, status: EffectStatus.delivered)
///       .having((e) => e.productId, 'productId', 'prd_1'),
/// ]);
/// ```
RecordedEffectMatcher<E> isRecordedEffect<E>({Object? delivery, Object? eager, Object? status}) =>
    ._(delivery, eager, status, features: const []);

/// Matches an `MkResponse` whose handler recorded no effect.
const Matcher hasNoEffects = _NoEffects();

/// The matcher that `isRecordedEffect` gives.
final class RecordedEffectMatcher<E> extends Matcher {
  const RecordedEffectMatcher._(
    this._delivery,
    this._eager,
    this._status, {
    required List<(Object? Function(E effect), String, Matcher)> features,
  }) : _features = features;

  final Object? _delivery;
  final Object? _eager;
  final Object? _status;
  final List<(Object? Function(E effect), String, Matcher)> _features;

  /// Gives a matcher that also checks the [feature] of the effect with [matcher]. The [description] names it.
  RecordedEffectMatcher<E> having(Object? Function(E effect) feature, String description, Object? matcher) =>
      ._(_delivery, _eager, _status, features: [..._features, (feature, description, wrapMatcher(matcher))]);

  Iterable<(String, Object?, Matcher)> _checks(SettledEffect item) => [
    if (_delivery != null) ('delivery', item.delivery, wrapMatcher(_delivery)),
    if (_eager != null) ('eager', item.eager, wrapMatcher(_eager)),
    if (_status != null) ('status', item.status, wrapMatcher(_status)),
    for (final (feature, name, matcher) in _features) (name, feature(item.effect as E), matcher),
  ];

  @override
  bool matches(Object? item, Map<Object?, Object?> matchState) {
    if (item is! SettledEffect || item.effect is! E) return false;
    for (final (name, value, matcher) in _checks(item)) {
      if (!matcher.matches(value, {})) {
        matchState['failed'] = (name, value, matcher);
        return false;
      }
    }
    return true;
  }

  @override
  Description describe(Description description) {
    description.add('a recorded effect of the type $E');
    if (_delivery != null) description.add(' with delivery ').addDescriptionOf(_delivery);
    if (_eager != null) description.add(' with eager ').addDescriptionOf(_eager);
    if (_status != null) description.add(' with status ').addDescriptionOf(_status);
    for (final (_, name, matcher) in _features) {
      description.add(' with $name: ').addDescriptionOf(matcher);
    }
    return description;
  }

  @override
  Description describeMismatch(
    Object? item,
    Description mismatchDescription,
    Map<Object?, Object?> matchState,
    bool verbose,
  ) {
    if (item is! SettledEffect) return mismatchDescription.add('is not a SettledEffect');
    if (item.effect is! E) return mismatchDescription.add('has an effect of the type ${item.effect.runtimeType}');
    // The match state is a map of `dynamic` values, so the pattern must test the type.
    // ignore: avoid-unrelated-type-assertions
    if (matchState['failed'] case (final String name, final value, Matcher _)) {
      return mismatchDescription.add('has $name ').addDescriptionOf(value);
    }
    return mismatchDescription;
  }
}

final class _NoEffects extends Matcher {
  const _NoEffects();

  @override
  bool matches(Object? item, Map<Object?, Object?> matchState) => item is MkResponse && item.effects.isEmpty;

  @override
  Description describe(Description description) => description.add('a response with no recorded effect');

  @override
  Description describeMismatch(
    Object? item,
    Description mismatchDescription,
    Map<Object?, Object?> matchState,
    bool verbose,
  ) => item is MkResponse
      ? mismatchDescription.add('has the effects ').addDescriptionOf(item.effects)
      : mismatchDescription.add('is not an MkResponse');
}
