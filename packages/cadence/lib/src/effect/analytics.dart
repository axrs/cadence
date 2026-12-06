/// Analytics: business events that a handler records as effects, and the sinks that get them.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:crypto/crypto.dart';

import '../http/request_id.dart';
import '../support/json_value.dart';
import '../telemetry/logger.dart';
import 'effect_id.dart';
import 'effects.dart';

/// The effect of one analytics event. Record it with `ctx.effects.analytics(event)`.
///
/// The event goes to a sink only if the request commits, as each effect. An `EffectRoute.analytics` route for the
/// type of the [event] must be in the `EffectRegistry`.
final class Analytics {
  /// Makes the effect of the [event].
  const Analytics(this.event);

  /// The event, for example `ProductPublishedEvent`. Its contract gives its Data.
  final Object event;

  @override
  String toString() => 'Analytics($event)';
}

/// Records analytics events as effects.
extension RecordAnalytics on Effects {
  /// Records an [Analytics] effect for the [event].
  ///
  /// ```dart
  /// ctx.effects.analytics(ProductPublishedEvent(productId: id, supplierId: supplier, price: price));
  /// ```
  void analytics(Object event) => record(Analytics(event));
}

/// One analytics event as a sink gets it: the Data of the event, with the ids of its effect and of its request.
final class AnalyticsEvent {
  /// Makes the event [name] with its [data].
  const AnalyticsEvent({
    required this.name,
    required this.data,
    required this.effectId,
    required this.requestId,
    required this.recordedAt,
    this.traceId,
  });

  /// The name of the contract of the event, for example `ProductPublishedEvent`.
  final String name;

  /// The Data of the event, from its contract.
  final Object? data;

  /// The id of the effect. A sink can use it to remove a duplicate, because delivery through the outbox is at
  /// least one time.
  final EffectId effectId;

  /// The id of the request that recorded the event.
  final RequestId requestId;

  /// The trace id of the request, or `null`.
  final String? traceId;

  /// The time when the handler recorded the event.
  final DateTime recordedAt;

  /// The event as Data. The time is in UTC, in RFC 3339.
  Map<String, Object?> toData() => {
    'event': name,
    'effectId': effectId,
    'requestId': requestId,
    'traceId': ?traceId,
    'recordedAt': recordedAt.toUtc().toIso8601String(),
    'data': data,
  };

  @override
  String toString() => 'AnalyticsEvent($name, $effectId)';
}

/// A place that gets the analytics events of an app.
///
/// Implement this class to send the events to a system of your choice. [send] must not throw: return a `Fail` if
/// the system does not accept the event. For an outbox route, the relay then tries again.
///
/// - [AnalyticsSink.stdout] writes each event as one JSON object on one line.
/// - [AnalyticsSink.none] drops each event.
abstract interface class AnalyticsSink {
  /// Writes each event as one JSON object on one line, with [write]. The default writer is `print`.
  const factory AnalyticsSink.stdout({LineWriter write}) = _LineSink;

  /// Drops each event.
  const factory AnalyticsSink.none() = _NoSink;

  /// Sends the [event]. This method does not throw.
  ///
  /// If the sink cannot send the event, gives a `Fail`.
  Future<Checked<void>> send(AnalyticsEvent event);
}

final class _LineSink implements AnalyticsSink {
  const _LineSink({this.write = print});

  final LineWriter write;

  @override
  Future<Checked<void>> send(AnalyticsEvent event) async {
    try {
      // An event can have a timestamp, a decimal or bytes. Change them into JSON values first.
      write(jsonEncode(jsonValueOf(event.toData())));
      return Checked.ok;
    } on Object {
      return Fail(Issues.single(const Unavailable()));
    }
  }
}

final class _NoSink implements AnalyticsSink {
  const _NoSink();

  @override
  Future<Checked<void>> send(AnalyticsEvent event) async => Checked.ok;
}

/// What the analytics route does with a personal field (`PersonalField`) of an event, before a sink gets it.
///
/// - [AnalyticsPolicy.drop] removes the field. This is the default.
/// - [AnalyticsPolicy.pseudonymize] changes the value into a pseudonym: an HMAC-SHA256 of the value with a key.
///   The same value with the same key gives the same pseudonym, so a sink can count the events of one person.
///
/// The policy reads the description of the contract of the event. It goes into objects, lists, maps and the
/// variants of a union. It does not go into a reference (`Lazy`), so do not put a personal field in a recursive
/// shape.
final class AnalyticsPolicy {
  /// Removes each personal field.
  const AnalyticsPolicy.drop() : _key = null;

  /// Changes each personal value into a pseudonym with the HMAC [key].
  ///
  /// Keep the [key] secret. With the key, a person can test a value against a pseudonym.
  const AnalyticsPolicy.pseudonymize(String key) : _key = key;

  final String? _key;

  /// Returns the [data] of an event with each personal field of its [description] removed or changed.
  Object? apply(SchemaDescription description, Object? data) => switch (_apply(description, data)) {
    _Dropped() => null,
    final value => value,
  };

  Object? _apply(SchemaDescription? description, Object? data) {
    if (description == null || data == null) return data;
    if (description.rules.personal) return _personal(data);
    final children = description.children;
    return switch ((description.type, data)) {
      ('object', final Map<Object?, Object?> map) => {
        for (final MapEntry(:key, :value) in map.entries)
          if (_apply(children['${key ?? 'null'}'], value) case final changed when changed is! _Dropped) key: changed,
      },
      ('list', final List<Object?> list) => [
        for (final item in list)
          if (_apply(children['item'], item) case final changed when changed is! _Dropped) changed,
      ],
      ('map', final Map<Object?, Object?> map) => _applyMap(children, map),
      ('union', final Map<Object?, Object?> map) => _applyUnion(description, map),
      _ => data,
    };
  }

  /// Gives the hash of a personal value, or [_Dropped] if the policy has no key.
  Object _personal(Object data) {
    final key = _key;
    if (key == null) return const _Dropped();
    final digest = Hmac(sha256, utf8.encode(key)).convert(utf8.encode(jsonEncode(jsonValueOf(data))));
    return 'p_${base64Url.encode(digest.bytes).replaceAll('=', '')}';
  }

  /// Applies the policy to the keys and the values of a [map]. A personal key also changes. Under `drop`, the entry
  /// is not in the result.
  Map<Object?, Object?> _applyMap(Map<String, SchemaDescription> children, Map<Object?, Object?> map) => {
    for (final MapEntry(:key, :value) in map.entries)
      if ((_apply(children['key'], key), _apply(children['value'], value)) case (
        final newKey,
        final changed,
      ) when newKey is! _Dropped && changed is! _Dropped)
        newKey: changed,
  };

  /// Applies the policy to the variant of a union that its discriminator chooses.
  ///
  /// With no discriminator, the policy applies each variant. A field that is personal in a variant is then not in
  /// the result.
  Object? _applyUnion(SchemaDescription description, Map<Object?, Object?> map) {
    final children = description.children;
    final discriminator = description.rules.discriminator;
    final variant = discriminator is String ? children['${map[discriminator] ?? 'null'}'] : null;
    if (variant != null) return _apply(variant, map);
    Object? result = map;
    for (final variant in children.values) {
      result = _apply(variant, result);
    }
    return result;
  }

  /// Returns the path of each sensitive field (`SensitiveField`) in the [description], for example `card.token`.
  ///
  /// An analytics event must not have a sensitive field. `App.build` fails for an analytics route with one.
  static List<String> sensitivePaths(SchemaDescription description, {String at = ''}) => [
    if (description.rules.sensitive) at.isEmpty ? '(the event)' : at,
    for (final MapEntry(:key, :value) in description.children.entries)
      ...sensitivePaths(value, at: at.isEmpty ? key : '$at.$key'),
  ];
}

/// The marker of a removed value.
final class _Dropped {
  const _Dropped();
}
