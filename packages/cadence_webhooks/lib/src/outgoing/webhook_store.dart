/// The subscriptions of outgoing webhooks, the log of their deliveries, and a store in memory.
library;

import 'dart:collection';

import 'package:cadence_contract/cadence_contract.dart';

/// Whether a subscription gets webhooks.
enum SubscriptionState {
  /// The subscription gets each event of its types.
  enabled,

  /// The subscription gets no events. A delivery job stops for it.
  disabled,
}

/// The id of a [WebhookSubscription].
///
/// The type is a view of the text. A `SubscriptionId` and a [MessageId] are different types, so a call cannot mix
/// them.
extension type const SubscriptionId(String value) implements String {}

/// The id of one message to the subscriptions. Each attempt of the message has the same id.
extension type const MessageId(String value) implements String {}

/// One endpoint of a customer that gets webhooks of some event types.
final class WebhookSubscription {
  /// Makes the subscription [id] of the [url], with the [secrets], for the [eventTypes].
  const WebhookSubscription({
    required this.id,
    required this.url,
    required this.secrets,
    required this.eventTypes,
    this.state = .enabled,
    this.failingSince,
    this.disabledAt,
    this.disabledReason,
  });

  /// The id of the subscription, for example `sub_1`.
  final SubscriptionId id;

  /// The URL that gets each `POST`.
  final Uri url;

  /// The signing secrets, newest first, each `whsec_<base64>`. Each delivery has one signature for each secret.
  final List<String> secrets;

  /// The event types that the subscription gets, for example `product.changed`. The type `*` is each type.
  final Set<String> eventTypes;

  /// Whether the subscription gets webhooks.
  final SubscriptionState state;

  /// The time of the first failed attempt after the last delivery, or `null` if the last attempt was a delivery.
  final DateTime? failingSince;

  /// The time that the subscription was disabled, or `null`.
  final DateTime? disabledAt;

  /// Why the subscription was disabled, for example `failing for 5 days`, or `null`.
  final String? disabledReason;

  /// Gives `true` if the subscription is enabled and gets the events of the [type].
  bool wants(String type) => state == .enabled && (eventTypes.contains(type) || eventTypes.contains('*'));

  @override
  String toString() => 'WebhookSubscription($id, $url, ${state.name}, ${secrets.length} secrets)';
}

/// Whether an attempt delivered the webhook.
enum AttemptOutcome {
  /// The endpoint answered with a `2xx` status.
  delivered,

  /// The endpoint answered with another status, did not answer in time, or was not allowed.
  failed,
}

/// One attempt to deliver one webhook message to one subscription.
final class WebhookAttempt {
  /// Makes the record of an attempt.
  const WebhookAttempt({
    required this.subscriptionId,
    required this.messageId,
    required this.eventType,
    required this.attempt,
    required this.at,
    required this.outcome,
    this.status,
    this.error,
    this.duration = Duration.zero,
  });

  /// The id of the subscription.
  final SubscriptionId subscriptionId;

  /// The `webhook-id` of the message. Each attempt of the message has the same id.
  final MessageId messageId;

  /// The event type of the message.
  final String eventType;

  /// The number of the attempt, from 1.
  final int attempt;

  /// The time that the attempt started.
  final DateTime at;

  /// Whether the attempt delivered the webhook.
  final AttemptOutcome outcome;

  /// The status that the endpoint answered, or `null` if it did not answer.
  final int? status;

  /// Why the attempt failed, for example `timeout`, or `null`.
  final String? error;

  /// The time from the start of the request to the end of the response.
  final Duration duration;

  @override
  String toString() =>
      'WebhookAttempt($subscriptionId, $messageId, #$attempt, ${outcome.name}, ${status ?? 'no status'})';
}

/// Keeps the subscriptions of outgoing webhooks.
///
/// Each method gives a `Fail` if the store cannot do the operation, and does not throw. A method on an unknown id
/// gives a `Fail` with `NotFound`, apart from [find].
abstract interface class SubscriptionStore {
  /// Adds the [subscription], or replaces the subscription with its id.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<void>> save(WebhookSubscription subscription);

  /// Gives the subscription [id], or `null` if there is none.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<WebhookSubscription?>> find(SubscriptionId id);

  /// Gives each enabled subscription that gets the events of the [eventType], in the sequence of the ids.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<List<WebhookSubscription>>> enabledFor(String eventType);

  /// Records the outcome of an attempt at the time [at], and gives the subscription after the change.
  ///
  /// A delivery clears `failingSince`. A failure sets `failingSince` to [at] if it has no value. Thus `failingSince`
  /// is the start of the failures, also after many failures.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<WebhookSubscription>> recordOutcome(
    SubscriptionId id, {
    required bool delivered,
    required DateTime at,
  });

  /// Disables the subscription [id] at the time [at], for the [reason].
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<void>> disable(SubscriptionId id, {required DateTime at, required String reason});

  /// Enables the subscription [id] again, and clears `failingSince`, `disabledAt` and `disabledReason`.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<void>> enable(SubscriptionId id);

  /// Removes the subscription [id].
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<void>> delete(SubscriptionId id);
}

/// Keeps the log of the attempts of outgoing webhooks.
///
/// Each method gives a `Fail` if the store cannot do the operation, and does not throw.
abstract interface class DeliveryStore {
  /// Adds the [attempt] to the log.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<void>> record(WebhookAttempt attempt);

  /// Gives the last [limit] attempts of the subscription [subscriptionId], newest first.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<List<WebhookAttempt>>> attempts(SubscriptionId subscriptionId, {int limit = 50});

  /// Removes each attempt that started before [before], and gives the number of attempts that it removed.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<int>> purge({required DateTime before});
}

/// A [SubscriptionStore] and a [DeliveryStore] in the memory of the process, for tests and `cadence dev`.
final class InMemoryWebhookStore implements SubscriptionStore, DeliveryStore {
  /// Makes an empty store.
  InMemoryWebhookStore();

  /// The subscriptions in the sequence of the ids, so that [enabledFor] does not sort them.
  final _subscriptions = SplayTreeMap<SubscriptionId, WebhookSubscription>();

  /// The attempts of each subscription, in the sequence of [record].
  final _attempts = <String, List<WebhookAttempt>>{};

  @override
  Future<Checked<void>> save(WebhookSubscription subscription) async {
    _subscriptions[subscription.id] = subscription;
    return const Pass(null);
  }

  @override
  Future<Checked<WebhookSubscription?>> find(SubscriptionId id) async => Pass(_subscriptions[id]);

  @override
  Future<Checked<List<WebhookSubscription>>> enabledFor(String eventType) async => Pass(
    _subscriptions.values.where((subscription) => subscription.wants(eventType)).toList(),
  );

  @override
  Future<Checked<WebhookSubscription>> recordOutcome(
    SubscriptionId id, {
    required bool delivered,
    required DateTime at,
  }) => _change(
    id,
    (old) => _copy(
      old,
      failingSince: delivered ? null : (old.failingSince ?? at),
      disabledAt: old.disabledAt,
      disabledReason: old.disabledReason,
    ),
  );

  @override
  Future<Checked<void>> disable(SubscriptionId id, {required DateTime at, required String reason}) => _change(
    id,
    (old) => _copy(old, state: .disabled, failingSince: old.failingSince, disabledAt: at, disabledReason: reason),
  );

  @override
  Future<Checked<void>> enable(SubscriptionId id) => _change(id, (old) => _copy(old, state: .enabled));

  @override
  Future<Checked<void>> delete(SubscriptionId id) async {
    if (_subscriptions.remove(id) == null) return Fail(Issues.single(NotFound('subscription', id: id)));
    return const Pass(null);
  }

  @override
  Future<Checked<void>> record(WebhookAttempt attempt) async {
    (_attempts[attempt.subscriptionId] ??= []).add(attempt);
    return const Pass(null);
  }

  @override
  Future<Checked<List<WebhookAttempt>>> attempts(SubscriptionId subscriptionId, {int limit = 50}) async => Pass(
    ([...?_attempts[subscriptionId]]..sort((a, b) => b.at.compareTo(a.at))).take(limit).toList(),
  );

  @override
  Future<Checked<int>> purge({required DateTime before}) async {
    var count = 0;
    for (final log in _attempts.values) {
      final length = log.length;
      log.removeWhere((attempt) => attempt.at.isBefore(before));
      count += length - log.length;
    }
    _attempts.removeWhere((_, log) => log.isEmpty);
    return Pass(count);
  }

  Future<Checked<WebhookSubscription>> _change(
    SubscriptionId id,
    WebhookSubscription Function(WebhookSubscription old) change,
  ) async {
    final old = _subscriptions[id];
    if (old == null) return Fail(Issues.single(NotFound('subscription', id: id)));
    return Pass(_subscriptions[id] = change(old));
  }

  static WebhookSubscription _copy(
    WebhookSubscription old, {
    SubscriptionState? state,
    DateTime? failingSince,
    DateTime? disabledAt,
    String? disabledReason,
  }) => .new(
    id: old.id,
    url: old.url,
    secrets: old.secrets,
    eventTypes: old.eventTypes,
    state: state ?? old.state,
    failingSince: failingSince,
    disabledAt: disabledAt,
    disabledReason: disabledReason,
  );
}
