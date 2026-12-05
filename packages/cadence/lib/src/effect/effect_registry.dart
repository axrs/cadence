/// The registration of the effects of an app.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../http/request_id.dart';
import '../support/clock.dart';
import '../support/retry_policy.dart';
import '../telemetry/logger.dart';
import '../trace/outbound_context.dart';
import '../trace/span_context.dart';
import 'analytics.dart';
import 'effect_id.dart';
import 'event_publisher.dart';

/// The facts that an effect handler gets about the effect.
final class EffectContext {
  /// Makes the context of one try to deliver an effect.
  const EffectContext({
    required this.effectId,
    required this.type,
    required this.requestId,
    required this.recordedAt,
    this.attempt = 1,
    this.traceId,
    this.traceparent,
    this.tracestate,
    this.deadline,
    Logger? logger,
  }) : _logger = logger;

  /// The id of the effect, a ULID. It does not change across retries. Use it as the idempotency key downstream.
  final EffectId effectId;

  /// The name of the type of the effect: the name of the contract, or the name of the route.
  final String type;

  /// The number of the try. The first try is 1.
  final int attempt;

  /// The id of the request that recorded the effect.
  final RequestId requestId;

  /// The trace id of the request, or `null`.
  final String? traceId;

  /// The W3C `traceparent` of the span that recorded the effect, or `null`. A job that the effect enqueues keeps it.
  final String? traceparent;

  /// The W3C `tracestate` of the trace, or `null`. The engine gives the `tracestate` of the request, if the effect
  /// runs after the response of the request.
  final String? tracestate;

  /// The span of this try, from [traceparent] and [tracestate], or `null` if the context has no `traceparent`.
  ///
  /// To send the trace to another system, use [outboundHeaders].
  SpanContext? get trace => SpanContext.parse(traceparent, tracestate: tracestate);

  /// The time when the handler recorded the effect.
  final DateTime recordedAt;

  /// The time when the runtime stops the work, or `null`. Use it for the time limits of calls to other systems.
  final DateTime? deadline;

  final Logger? _logger;

  static final _none = Logger.none();

  /// Gives the headers that send the trace of this try to another system, for each HTTP client.
  ///
  /// The headers are `traceparent` with a new child span of [trace], and `tracestate` if the trace has it. If
  /// [requestId] is `true`, the headers also have `x-request-id` with the [requestId] of the context. Call this
  /// method one time for each call.
  Map<String, String> outboundHeaders({bool requestId = false}) =>
      outboundHeadersOf(trace, requestId: requestId ? this.requestId : null);

  /// Gives the time to the [deadline], less the [margin], for the timeout of a call to another system.
  ///
  /// If the time is less than the margin, gives `Duration.zero`. If the context has no deadline, gives `null`. Give
  /// a [clock] in tests.
  Duration? timeLeft({Duration margin = const Duration(milliseconds: 250), Clock clock = const Clock.system()}) =>
      timeLeftOf(clock, margin, deadline);

  /// The logger of this try.
  ///
  /// Each record has the fields of the logger that the engine gave, for example `method` and `path` of the request
  /// that recorded the effect. Each record also has `requestId`, `traceId`, `effect` (the [type]), `effectId` and
  /// `attempt`. If the logger of the engine has a `requestId` or a `traceId` already, the record keeps it. If the
  /// context has no logger, the logger drops each record.
  Logger get logger {
    final base = _logger ?? _none;
    return base.child({
      if (!base.context.containsKey('requestId')) 'requestId': requestId,
      if (!base.context.containsKey('traceId')) 'traceId': ?traceId,
      'effect': type,
      'effectId': effectId,
      'attempt': attempt,
    });
  }
}

/// A function that does an effect of the type [E] with the dependencies [D].
///
/// It returns a `Checked` and does not throw.
typedef EffectHandler<E, D> = Future<Checked<void>> Function(E effect, EffectContext ctx, D deps);

/// When the engine delivers an effect.
enum EffectDelivery {
  /// After the response, in the same process, if the request commits. This is best effort: the effect runs one
  /// time at most, and the engine can drop it.
  afterCommit,

  /// Through the outbox. The engine adds the effect to the outbox in the unit of work of the request. Thus the effect
  /// commits or rolls back with the data. A relay then delivers it at least one time.
  outbox,
}

/// The registration of one type of effect: its delivery mode and its handler.
final class EffectRoute<D> {
  const EffectRoute._({
    required this.name,
    required this.delivery,
    required bool Function(Object effect) accepts,
    required EffectHandler<Object, D> handle,
    this.eager = false,
    this.retry,
    Checked<Object?> Function(Object effect)? encode,
    Checked<Object> Function(Object? data)? decode,
    SchemaDescription Function()? describe,
    String? Function(Object effect)? orderingKey,
    SchemaDescription Function()? analytics,
    this.topic,
  }) : _accepts = accepts,
       _handle = handle,
       _encode = encode,
       _decode = decode,
       _describe = describe,
       _orderingKey = orderingKey,
       _analytics = analytics;

  /// Registers the effects of the type [E] for delivery after the commit, with [handle].
  ///
  /// Use it only if a lost effect costs nothing important, for example a purge of a cache. The default [name] is
  /// the name of [E].
  static EffectRoute<D> afterCommit<E extends Object, D>({required EffectHandler<E, D> handle, String? name}) => ._(
    name: name ?? '$E',
    delivery: .afterCommit,
    accepts: (effect) => effect is E,
    handle: (effect, ctx, deps) => handle(_cast<E>(effect), ctx, deps),
  );

  /// Registers the effects of the type [E] for delivery through the outbox, with [handle].
  ///
  /// The outbox keeps each effect as the Data of its [contract], so a relay in another process can parse it. Use
  /// this route if a lost effect needs a person to repair it. Examples are a domain event and an email.
  ///
  /// - [eager]: if `true`, the engine also delivers the effect after the response. The relay delivers each effect
  ///   that the engine did not deliver.
  /// - [orderingKey]: the key of the sequence of an effect. The relay delivers the effects with one key in sequence.
  /// - [retry]: the attempts and the backoff of the relay for this route. The default is the policy of the relay.
  /// - [name]: the default is the name of the [contract].
  ///
  /// Delivery is at least one time, so [handle] must be safe to repeat. Use `ctx.effectId` as the idempotency key.
  static EffectRoute<D> outbox<E extends Object, D>(
    Contract<E> contract, {
    required EffectHandler<E, D> handle,
    bool eager = false,
    String Function(E effect)? orderingKey,
    RetryPolicy? retry,
    String? name,
  }) => ._(
    name: name ?? contract.name,
    delivery: .outbox,
    accepts: (effect) => effect is E,
    handle: (effect, ctx, deps) => handle(_cast<E>(effect), ctx, deps),
    eager: eager,
    retry: retry,
    encode: (effect) => contract.encode(_cast<E>(effect)),
    describe: contract.describe,
    decode: (data) => switch (contract.parse(data)) {
      Pass(:final value) => Pass(value),
      Fail(:final issues) => Fail(
        Issues.of(Issue(ContractViolation(contract.name, direction: .row), causes: issues)),
      ),
    },
    orderingKey: orderingKey == null ? null : (effect) => orderingKey(_cast<E>(effect)),
  );

  /// Registers the effects of the type [E] for delivery through the outbox to a broker, with the [publisher].
  ///
  /// The route gives each effect to the publisher as a [CloudEvent]. The id is the id of the effect. The type is the
  /// name of the [contract]. The time is the time of the record. The event also has the [source], the [topic],
  /// the `traceparent` of the request, and the ordering key. The AsyncAPI document shows the [topic].
  ///
  /// The other options are the options of [outbox]. Delivery is at least one time, so a consumer must drop an event
  /// with an id that it saw before.
  static EffectRoute<D> publish<E extends Object, D>(
    Contract<E> contract, {
    required EventPublisher Function(D deps) publisher,
    required String topic,
    required String source,
    bool eager = false,
    String Function(E effect)? orderingKey,
    RetryPolicy? retry,
    String? name,
  }) => outbox<E, D>(
    contract,
    handle: _publisher(contract, publisher, (topic: topic, source: source, orderingKey: orderingKey)),
    eager: eager,
    orderingKey: orderingKey,
    retry: retry,
    name: name,
  )._withTopic(topic);

  /// Gives the handler that publishes an effect as a `CloudEvent` on the topic of [at], with the [publisher].
  static EffectHandler<E, D> _publisher<E extends Object, D>(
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

  /// Registers the effects of the type [E] for delivery through the outbox, with their own [encode] and [decode].
  ///
  /// Use [outbox] for an effect with a contract. Use this factory for an effect that has its own Data form, for
  /// example the built-in `EnqueueJob`. The [encode] function must give a `ContractViolation` for an effect that is
  /// not correct, and [decode] must parse the Data that [encode] gives.
  static EffectRoute<D> outboxEncoded<E extends Object, D>({
    required String name,
    required Checked<Object?> Function(E effect) encode,
    required Checked<E> Function(Object? data) decode,
    required EffectHandler<E, D> handle,
    SchemaDescription Function()? describe,
    bool eager = false,
    RetryPolicy? retry,
  }) => ._(
    name: name,
    delivery: .outbox,
    accepts: (effect) => effect is E,
    handle: (effect, ctx, deps) => handle(_cast<E>(effect), ctx, deps),
    eager: eager,
    retry: retry,
    encode: (effect) => encode(_cast<E>(effect)),
    decode: (data) => switch (decode(data)) {
      Pass(:final value) => Pass(value),
      Fail(:final issues) => Fail(issues),
    },
    describe: describe,
  );

  /// Registers the analytics events of the type [E], with their [contract], for the [sink].
  ///
  /// A handler records an event with `ctx.effects.analytics(event)`. The route gives the Data of the event and the
  /// ids of its effect to the sink of the dependencies.
  ///
  /// - [policy]: what the route does with a personal field (`PersonalField`) before the sink gets the event. The
  ///   default removes the field.
  /// - [delivery]: the default is `afterCommit`, which is best effort. Use `outbox` for an event that must not be
  ///   lost, for example an event for billing. The relay then delivers it at least one time.
  /// - [retry]: the attempts and the backoff of the relay for an outbox route.
  /// - [name]: the default is the name of the [contract].
  static EffectRoute<D> analytics<E extends Object, D>(
    Contract<E> contract, {
    required AnalyticsSink Function(D deps) sink,
    AnalyticsPolicy policy = const AnalyticsPolicy.drop(),
    EffectDelivery delivery = .afterCommit,
    RetryPolicy? retry,
    String? name,
  }) {
    final outbox = delivery == .outbox;
    return EffectRoute._(
      name: name ?? contract.name,
      delivery: delivery,
      accepts: (effect) => effect is Analytics && effect.event is E,
      handle: _analyticsHandler(contract, sink, policy),
      retry: outbox ? retry : null,
      encode: outbox ? (effect) => contract.encode(_eventOf<E>(effect)) : null,
      decode: outbox ? _analyticsDecoder(contract) : null,
      describe: outbox ? contract.describe : null,
      analytics: contract.describe,
    );
  }

  /// Gives the [effect] as an [E].
  ///
  /// The registry keeps the routes of all types together, so it does not know [E]. Call this step only after the
  /// `accepts` check of the route. That check makes sure that the cast is correct.
  static E _cast<E>(Object effect) => effect as E;

  /// Gives the event of the analytics [effect] as an [E]. Call this step only after the `accepts` check of the route.
  static E _eventOf<E>(Object effect) => (effect as Analytics).event as E;

  /// Gives the handler that sends an analytics event to the [sink], after the [policy] for the personal fields.
  ///
  /// The handler reads the description of the [contract] one time.
  static EffectHandler<Object, D> _analyticsHandler<E extends Object, D>(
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
  static Checked<Object> Function(Object? data) _analyticsDecoder<E extends Object>(Contract<E> contract) =>
      (data) => switch (contract.parse(data)) {
        Pass(:final value) => Pass(Analytics(value)),
        Fail(:final issues) => Fail(
          Issues.of(Issue(ContractViolation(contract.name, direction: .row), causes: issues)),
        ),
      };

  /// The name of the type of effect, for the logs and the `EffectContext`.
  final String name;

  /// When the engine delivers the effect.
  final EffectDelivery delivery;

  /// The topic of a route of [publish], or `null`. The AsyncAPI document gives it as the address of the channel.
  final String? topic;

  /// Whether the engine also delivers an outbox effect after the response. It is `false` for other routes.
  final bool eager;

  /// The attempts and the backoff of the relay for an outbox route, or `null` for the policy of the relay.
  final RetryPolicy? retry;

  final bool Function(Object effect) _accepts;
  final EffectHandler<Object, D> _handle;
  final Checked<Object?> Function(Object effect)? _encode;
  final Checked<Object> Function(Object? data)? _decode;
  final SchemaDescription Function()? _describe;
  final String? Function(Object effect)? _orderingKey;
  final SchemaDescription Function()? _analytics;

  /// The description of the contract of the events of an analytics route, or `null` for another route.
  SchemaDescription? describeAnalytics() => _analytics?.call();

  /// Whether this route is for [effect].
  bool accepts(Object effect) => _accepts(effect);

  /// Gives the Data of [effect] from the contract of an outbox route. The Data must parse again with the contract.
  ///
  /// If the Data does not parse, gives `Fail` with `ContractViolation`. A route that is not an outbox route gives
  /// `Pass` with `null`. Give only an effect that this route [accepts].
  Checked<Object?> encode(Object effect) => _encode?.call(effect) ?? const Pass(null);

  /// Gives the effect from its [data], with the contract of an outbox route. The relay uses it.
  ///
  /// If the [data] does not parse, gives `Fail` with `ContractViolation`. A route that is not an outbox route gives
  /// `Fail` with `Unexpected`.
  Checked<Object> decode(Object? data) =>
      _decode?.call(data) ??
      Fail(Issues.single(Unexpected(StateError('The effect route $name is not an outbox route. It has no contract.'))));

  /// Gives the description of the contract of an outbox route, for the contract snapshot. Other routes give `null`.
  SchemaDescription? describe() => _describe?.call();

  /// Gives the key of the sequence of [effect], or `null` if the route has no key.
  String? orderingKeyOf(Object effect) => _orderingKey?.call(effect);

  /// Calls the handler with [effect]. Give only an effect that this route [accepts].
  Future<Checked<void>> handle(Object effect, EffectContext ctx, D deps) => _handle(effect, ctx, deps);

  @override
  String toString() => 'EffectRoute($name, ${delivery.name})';
}

/// All the effect routes of an app. The engine and the relay use the same registry.
final class EffectRegistry<D> {
  /// Makes a registry with the [routes].
  EffectRegistry(List<EffectRoute<D>> routes) : routes = List.unmodifiable(routes);

  /// A registry with no routes. An effect that a handler records with this registry is an error.
  const EffectRegistry.none() : routes = const [];

  /// The routes, in the sequence that the app gave.
  final List<EffectRoute<D>> routes;

  /// Gives the first route that accepts [effect], or `null` if no route accepts it.
  EffectRoute<D>? routeFor(Object effect) {
    for (final route in routes) {
      if (route.accepts(effect)) return route;
    }
    return null;
  }

  /// Gives the first route with the [name], or `null` if no route has the name.
  EffectRoute<D>? routeNamed(String name) {
    for (final route in routes) {
      if (route.name == name) return route;
    }
    return null;
  }
}
