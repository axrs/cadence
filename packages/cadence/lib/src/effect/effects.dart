/// The effects that a handler records.
library;

import 'effect_id.dart';
import 'ulid.dart';

/// An effect that a handler recorded, with the id and the time of the record.
final class RecordedEffect {
  /// Makes the record of [effect] with the [effectId] and the time [recordedAt].
  const RecordedEffect(this.effect, {required this.effectId, required this.recordedAt});

  /// The effect: an immutable value of the app.
  final Object effect;

  /// The id of the effect, a ULID. It does not change across retries. Use it as the idempotency key downstream.
  final EffectId effectId;

  /// The time of the record.
  final DateTime recordedAt;

  @override
  String toString() => 'RecordedEffect(${effect.runtimeType}, $effectId)';
}

/// The effects of one request.
///
/// A handler records an effect. It does not do the effect. The engine keeps each effect until it knows the result
/// of the request. If the request commits, the engine delivers the effects. If the request rolls back, the engine
/// discards them. The `EffectRegistry` of the app gives the delivery mode, not the handler.
final class Effects {
  /// Makes an empty set of effects.
  ///
  /// The [newId] function gives the id of each effect. The default gives ULIDs in a strict order, so that the ids sort
  /// in the sequence of [record], also in one millisecond. The [clock] gives the time of
  /// each record. The default is the current UTC time.
  Effects({String Function()? newId, DateTime Function()? clock})
    : _newId = newId ?? monotonicUlids(),
      _clock = clock ?? _utcNow;

  final String Function() _newId;
  final DateTime Function() _clock;
  final List<RecordedEffect> _records = [];

  /// Keeps [effect] until the engine knows the result of the request.
  ///
  /// Gives the record, with the id of the effect. This method does not fail. If the registry has no route for the
  /// type of [effect], the engine finds the problem when it settles the request.
  RecordedEffect record(Object effect) {
    final entry = RecordedEffect(effect, effectId: EffectId(_newId()), recordedAt: _clock());
    _records.add(entry);
    return entry;
  }

  /// The effects, in the sequence of [record]. The list does not change.
  List<Object> get recorded => .unmodifiable(_records.map((record) => record.effect));

  /// The records of the effects, with their ids, in the sequence of [record]. The list does not change.
  List<RecordedEffect> get records => .unmodifiable(_records);

  @override
  String toString() => 'Effects(${_records.length})';
}

DateTime _utcNow() => .now().toUtc();
