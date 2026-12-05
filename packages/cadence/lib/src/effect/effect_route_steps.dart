part of 'effect_registry.dart';

/// The steps of [EffectRoute] that add a topic to a route.
extension _RouteSteps<D> on EffectRoute<D> {
  /// Gives this route with the [topic].
  EffectRoute<D> _withTopic(String topic) => ._(
    name: name,
    delivery: delivery,
    accepts: _accepts,
    handle: _handle,
    eager: eager,
    retry: retry,
    encode: _encode,
    decode: _decode,
    describe: _describe,
    orderingKey: _orderingKey,
    analytics: _analytics,
    topic: topic,
  );
}

/// Gives the handler that publishes an effect as a `CloudEvent` on the topic of [at], with the [publisher].
EffectHandler<E, D> _publisher<E extends Object, D>(
  Contract<E> contract,
  EventPublisher Function(D deps) publisher,
  ({String topic, String source, String Function(E effect)? orderingKey}) at,
) =>
    (effect, ctx, deps) async => switch (contract.encode(effect)) {
      Fail(:final issues) => Fail(issues),
      Pass(value: final data) => publisher(deps).publish(
        CloudEvent(
          id: ctx.effectId,
          type: contract.name,
          source: at.source,
          time: ctx.recordedAt,
          topic: at.topic,
          data: data,
          traceparent: ctx.traceparent,
          orderingKey: at.orderingKey?.call(effect),
        ),
      ),
    };

/// Gives the [effect] as an [E].
///
/// The registry keeps the routes of all types together, so it does not know [E]. Call this step only after the
/// `accepts` check of the route. That check makes sure that the cast is correct.
E _cast<E>(Object effect) => effect as E;

/// Gives the event of the analytics [effect] as an [E]. Call this step only after the `accepts` check of the route.
E _eventOf<E>(Object effect) => (effect as Analytics).event as E;

/// Gives the handler that sends an analytics event to the [sink], after the [policy] for the personal fields.
///
/// The handler reads the description of the [contract] one time.
EffectHandler<Object, D> _analyticsHandler<E extends Object, D>(
  Contract<E> contract,
  AnalyticsSink Function(D deps) sink,
  AnalyticsPolicy policy,
) {
  SchemaDescription? described;
  return (effect, ctx, deps) async {
    final event = _eventOf<E>(effect);
    final description = described ??= contract.describe();
    return switch (contract.encode(event)) {
      Fail(:final issues) => Fail(issues),
      Pass(value: final data) => sink(deps).send(
        AnalyticsEvent(
          name: contract.name,
          data: policy.apply(description, data),
          effectId: ctx.effectId,
          requestId: ctx.requestId,
          traceId: ctx.traceId,
          recordedAt: ctx.recordedAt,
        ),
      ),
    };
  };
}

/// Gives the function that parses the Data of an outbox analytics event with the [contract].
Checked<Object> Function(Object? data) _analyticsDecoder<E extends Object>(Contract<E> contract) =>
    (data) => switch (contract.parse(data)) {
      Pass(:final value) => Pass(Analytics(value)),
      Fail(:final issues) => Fail(
        Issues.of(Issue(ContractViolation(contract.name, direction: .row), causes: issues)),
      ),
    };
