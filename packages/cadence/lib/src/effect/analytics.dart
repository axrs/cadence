/// Analytics: business events that a handler records as effects, and the sinks that get them.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';

import '../telemetry/logger.dart';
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
  final String effectId;

  /// The id of the request that recorded the event.
  final String requestId;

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
abstract class AnalyticsSink {
  /// Lets a subclass have a `const` constructor.
  const AnalyticsSink();

  /// Writes each event as one JSON object on one line, with [write]. The default writer is `print`.
  const factory AnalyticsSink.stdout({LineWriter write}) = _LineSink;

  /// Drops each event.
  const factory AnalyticsSink.none() = _NoSink;

  /// Sends the [event]. This method does not throw.
  Future<Checked<void>> send(AnalyticsEvent event);
}

final class _LineSink extends AnalyticsSink {
  const _LineSink({this.write = print});

  final LineWriter write;

  @override
  Future<Checked<void>> send(AnalyticsEvent event) async {
    try {
      write(jsonEncode(event.toData()));
      return Checked.ok;
    } on Object {
      return Fail(Issues.single(const Unavailable()));
    }
  }
}

final class _NoSink extends AnalyticsSink {
  const _NoSink();

  @override
  Future<Checked<void>> send(AnalyticsEvent event) async => Checked.ok;
}
