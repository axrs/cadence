/// The groups of the settings of `App.build`. Each group keeps the settings of one task together.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../effect/effect_registry.dart';
import '../effect/effect_settler.dart';
import '../effect/outbox_store.dart';
import '../idempotency/idempotency_key.dart';
import '../idempotency/idempotency_store.dart';
import '../job/job.dart';
import '../job/job_store.dart';
import '../job/outbox_relay_job.dart';

/// The idempotency keys of an app: the store of the keys and the policy of the keys.
///
/// ```dart
/// idempotency: IdempotencyKeys(store: (deps) => deps.idempotency),
/// ```
final class IdempotencyKeys<D> {
  /// Makes the group. The default has no store and the default policy.
  const IdempotencyKeys({this.store, this.policy = const IdempotencyPolicy()});

  /// Gives the idempotency store from the dependencies of a request, or `null` if the app has no store.
  ///
  /// The engine calls it with the bound dependencies, so the store can use the transaction of the request. An
  /// endpoint that uses idempotency keys needs a store.
  final IdempotencyStore Function(D dependencies)? store;

  /// Gives [store] as a function of the dependencies [A] of the app, or `null` if [store] is `null`.
  ///
  /// `App.build` calls this method. Dart can infer a wider type for the dependencies of the app, for example
  /// `Object?`. Then a read of [store] from outside the class throws a `TypeError`. The function of this method reads
  /// [store] in the class, and checks that the dependencies are a [D] when it runs. If they are not, the error names
  /// the setting and the two types.
  IdempotencyStore Function(A dependencies)? storeOf<A>() => switch (store) {
    final store? => (dependencies) => store(_dependenciesFor<D>(dependencies, 'idempotency.store')),
    null => null,
  };

  /// The settings of the idempotency keys, for example if a key with no quotes is correct.
  final IdempotencyPolicy policy;
}

/// The delivery of the effects of an app: the routes of the effects, the outbox store and the relay.
///
/// ```dart
/// effects: EffectHandling(
///   registry: EffectRegistry([EffectRoute.outbox<NoteAdded>(handle: notifyIndex)]),
///   outbox: (deps) => deps.outbox,
/// ),
/// ```
final class EffectHandling<D> {
  /// Makes the group. The default has no routes, no outbox store, the default options of the relay, and a limit of
  /// 1,000 effects.
  const EffectHandling({
    this.registry = const EffectRegistry.none(),
    this.outbox,
    this.relay = const RelayJobOptions(),
    this.maxEffects = EffectSettler.defaultMaxEffects,
  });

  /// The delivery of each type of effect that a handler records.
  ///
  /// An effect handler gets the dependencies from `unbound` of `App.build`, or from the root if it is a `D`. Else it
  /// gets them from the `unbound` function of the work. If the registry has routes and there is no such function, the build fails.
  final EffectRegistry<D> registry;

  /// Gives the outbox store from the dependencies of a request, or `null` if the app has no outbox.
  ///
  /// The engine calls it with the bound dependencies, and adds the outbox effects in the unit of work. An outbox route
  /// in [registry] needs it. The jobs of an app also need it, because `EnqueueJob` goes through the outbox.
  final OutboxStore Function(D dependencies)? outbox;

  /// Gives [outbox] as a function of the dependencies [A] of the app, or `null` if [outbox] is `null`.
  ///
  /// `App.build` calls this method. Dart can infer a wider type for the dependencies of the app, for example
  /// `Object?`. Then a read of [outbox] from outside the class throws a `TypeError`. The function of this method reads
  /// [outbox] in the class, and checks that the dependencies are a [D] when it runs. If they are not, the error names the
  /// setting and the two types.
  OutboxStore Function(A dependencies)? outboxOf<A>() => switch (outbox) {
    final outbox? => (dependencies) => outbox(_dependenciesFor<D>(dependencies, 'effects.outbox')),
    null => null,
  };

  /// The options of the built-in job that runs the outbox relay, or `null` to not add the job.
  ///
  /// If the app has jobs, a job store, an [outbox] and a work, the build adds this job, with its own queue.
  final RelayJobOptions? relay;

  /// The maximum number of effects that one request or one job attempt can record.
  ///
  /// A request with more effects gets `500`, and its work rolls back. A job attempt with more effects fails. The
  /// issue is `TooLarge` (items) at `/effects`. Thus one request or one attempt does not write a very large
  /// transaction. `JobRunner.of` uses this limit. If the value is less than 1, `App.build` fails.
  final int maxEffects;
}

/// The background jobs of an app: the jobs and the job store.
///
/// ```dart
/// jobs: Jobs(registry: JobRegistry([sendDigest]), store: (deps) => deps.jobs),
/// ```
final class Jobs<D> {
  /// Makes the group. The default has no jobs and no store.
  const Jobs({this.registry = const JobRegistry.none(), this.store});

  /// The background jobs of the app and the options of their queues.
  ///
  /// A job handler gets the dependencies as an effect handler does. The build fails for each problem of
  /// `JobRegistry.problems`. If the registry is not empty, the build adds the built-in outbox route of `EnqueueJob`.
  /// Then the app needs a work, an outbox store and a [store].
  final JobRegistry<D> registry;

  /// Gives the job store from the dependencies of a work, or `null` if the app has no store.
  ///
  /// The `EnqueueJob` route gives each job to it.
  final JobStore Function(D dependencies)? store;

  /// Gives [store] as a function of the dependencies [A] of the app, or `null` if [store] is `null`.
  ///
  /// `App.build` calls this method. Dart can infer a wider type for the dependencies of the app, for example
  /// `Object?`. Then a read of [store] from outside the class throws a `TypeError`. The function of this method reads
  /// [store] in the class, and checks that the dependencies are a [D] when it runs. If they are not, the error names
  /// the setting and the two types.
  JobStore Function(A dependencies)? storeOf<A>() => switch (store) {
    final store? => (dependencies) => store(_dependenciesFor<D>(dependencies, 'jobs.store')),
    null => null,
  };
}

/// The languages of the problems of an app.
///
/// ```dart
/// languages: Languages(others: {'de': GermanMessages()}),
/// ```
final class Languages {
  /// Makes the group. The default is English only.
  const Languages({
    this.messages = const EnglishIssueMessages(),
    this.others = const {},
    this.defaultLanguage = 'en',
  });

  /// The messages and the titles of the problems in the [defaultLanguage].
  final IssueMessages messages;

  /// The messages of each other language, by its language tag, for example `de` or `pt-BR`.
  ///
  /// The engine chooses the language from `Accept-Language`, and never gives a 406 for it. If the header agrees with
  /// no language, a problem uses [messages]. If this map is not empty, each response has `Vary: Accept-Language`, and
  /// each problem has `Content-Language`.
  final Map<String, IssueMessages> others;

  /// The language tag of [messages]. The default is `en`.
  final String defaultLanguage;
}

/// Gives the [dependencies] as a [D] for the function of the [setting], for example `idempotency.store`.
///
/// If the [dependencies] are not a [D], throws a `StateError` that names the [setting] and the two types. Only a
/// function of the engine calls this function, and the safety net of the engine catches the error. A bare cast gives
/// a `TypeError` that does not name the setting.
D _dependenciesFor<D>(Object? dependencies, String setting) {
  if (dependencies is D) return dependencies;
  throw StateError(
    'the function of `$setting` takes a `$D`, but the dependencies of the request are a '
    '`${dependencies.runtimeType}`. Give the setting a function of the type of the dependencies of the request',
  );
}
