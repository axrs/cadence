/// The registration of the effects of an app.
library;

import 'package:cadence_contract/cadence_contract.dart';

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
    this.deadline,
  });

  /// The id of the effect, a ULID. It does not change across retries. Use it as the idempotency key downstream.
  final String effectId;

  /// The name of the type of the effect: the name of the contract, or the name of the route.
  final String type;

  /// The number of the try. The first try is 1.
  final int attempt;

  /// The id of the request that recorded the effect.
  final String requestId;

  /// The trace id of the request, or `null`.
  final String? traceId;

  /// The time when the handler recorded the effect.
  final DateTime recordedAt;

  /// The time when the runtime stops the work, or `null`. Use it for the time limits of calls to other systems.
  final DateTime? deadline;
}

/// A function that does an effect of the type [E] with the dependencies [D].
///
/// It returns a `Checked` and does not throw.
typedef EffectHandler<E, D> = Future<Checked<void>> Function(E effect, EffectContext ctx, D dependencies);

/// When the engine delivers an effect.
enum EffectDelivery {
  /// After the response, in the same process, if the request commits. This is best effort: the effect runs one
  /// time at most, and the engine can drop it.
  afterCommit,
}

/// The registration of one type of effect: its delivery mode and its handler.
final class EffectRoute<D> {
  const EffectRoute._(this.name, this.delivery, this._accepts, this._handle);

  /// Registers the effects of the type [E] for delivery after the commit, with [handle].
  ///
  /// Use it only if a lost effect costs nothing important, for example a purge of a cache. The default [name] is
  /// the name of [E].
  static EffectRoute<D> afterCommit<E extends Object, D>({required EffectHandler<E, D> handle, String? name}) =>
      EffectRoute._(
        name ?? '$E',
        EffectDelivery.afterCommit,
        (effect) => effect is E,
        (effect, ctx, dependencies) => handle(effect as E, ctx, dependencies),
      );

  /// The name of the type of effect, for the logs and the `EffectContext`.
  final String name;

  /// When the engine delivers the effect.
  final EffectDelivery delivery;

  final bool Function(Object effect) _accepts;
  final EffectHandler<Object, D> _handle;

  /// Whether this route is for [effect].
  bool accepts(Object effect) => _accepts(effect);

  /// Calls the handler with [effect]. Give only an effect that this route [accepts].
  Future<Checked<void>> handle(Object effect, EffectContext ctx, D dependencies) => _handle(effect, ctx, dependencies);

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
}
