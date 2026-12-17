/// Outgoing webhooks: a handler records a message, and two jobs sign and send it to each subscription.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '../standard_webhooks.dart';
import 'webhook_store.dart';

part 'webhook_delivery_job.dart';
part 'webhook_target_check.dart';

/// Sends a `POST` of the [body] with the [headers] to the [url], and gives the status of the response.
///
/// The function must not follow a redirect. If the endpoint does not answer in the [timeout], give a `Fail`.
typedef WebhookPost =
    Future<Checked<int>> Function(Uri url, Map<String, String> headers, List<int> body, {required Duration timeout});

/// Gives the addresses of the [host].
typedef ResolveHost = Future<Checked<List<InternetAddress>>> Function(String host);

/// An event that the app sends to the webhook subscriptions of its [type], with the [contract] of its data.
///
/// Give each event to `OutgoingWebhooks.events`. Then a handler records a value of the type [E] as an effect. The
/// AsyncAPI document of `cadence openapi --asyncapi` shows the event with the schema of its contract:
///
/// ```dart
/// const productChanged = WebhookEvent<ProductChanged>('product.changed', ProductChanged.contract);
/// ```
final class WebhookEvent<E extends Object> {
  /// Makes the event of the [type] with the [contract] of its data.
  const WebhookEvent(this.type, this.contract);

  /// The event type, for example `product.changed`. The subscriptions choose their events by this type.
  final String type;

  /// The contract of the data of the event.
  final Contract<E> contract;

  /// Gives the outbox route of the event. The route enqueues the [fanOut] job in the [store].
  EffectRoute<D> _route<D>(Job<WebhookMessage, D> fanOut, JobStore Function(D deps) store) => EffectRoute.outbox(
    contract,
    name: type,
    handle: (value, ctx, deps) async => switch (contract.encode(value).andThen(StoredData.toText)) {
      Fail(:final issues) => Fail(issues),
      Pass(value: final text) => await store(deps).enqueue(_queuedJob(fanOut, ctx, text)),
    },
  );

  /// Gives the job that sends the JSON [text] of the event to the subscriptions with the [fanOut] job.
  ///
  /// The job has the id of the effect, and it is due at once.
  QueuedJob _queuedJob<D>(Job<WebhookMessage, D> fanOut, EffectContext ctx, String text) => QueuedJob(
    jobId: JobId(ctx.effectId),
    name: fanOut.name,
    input: WebhookMessage.contract.toData(WebhookMessage(type: type, data: text)),
    enqueuedAt: ctx.recordedAt,
    dueAt: ctx.recordedAt,
    queue: fanOut.queue.name,
    requestId: ctx.requestId,
    traceId: ctx.traceId,
    traceparent: ctx.traceparent,
  );
}

/// A message to the subscriptions of its [type]. The [data] is the JSON text of the `data` of the payload.
final class WebhookMessage {
  /// Makes the message.
  const WebhookMessage({required this.type, required this.data});

  /// The event type, for example `product.changed`.
  final String type;

  /// The JSON text of the data of the event.
  final String data;

  /// The contract of the message, the input of the fan-out job.
  static const contract = Contract<WebhookMessage>(
    name: 'WebhookMessage',
    schema: ObjectRule(_read),
    toData: _toData,
  );

  static Checked<WebhookMessage> _read(ObjectReader reader) {
    final type = reader.required('type', const TextRule(minLength: 1, maxLength: 200));
    final data = reader.required('data', const TextRule());
    return reader.build(() => WebhookMessage(type: type.value, data: data.value));
  }

  static Object? _toData(WebhookMessage message) => {'type': message.type, 'data': message.data};
}

/// The delivery of one message to one subscription, the input of the delivery job.
final class WebhookDelivery {
  /// Makes the delivery.
  const WebhookDelivery({
    required this.subscriptionId,
    required this.messageId,
    required this.type,
    required this.body,
  });

  /// The id of the subscription.
  final SubscriptionId subscriptionId;

  /// The `webhook-id` of the message.
  final MessageId messageId;

  /// The event type of the message.
  final String type;

  /// The JSON text of the payload. Each attempt sends the same text.
  final String body;

  /// The contract of the delivery.
  static const contract = Contract<WebhookDelivery>(
    name: 'WebhookDelivery',
    schema: ObjectRule(_read),
    toData: _toData,
  );

  static Checked<WebhookDelivery> _read(ObjectReader reader) {
    final subscription = reader.required('subscriptionId', const TextRule(minLength: 1));
    final message = reader.required('messageId', const TextRule(minLength: 1));
    final type = reader.required('type', const TextRule(minLength: 1));
    final body = reader.required('body', const TextRule());
    return reader.build(
      () => WebhookDelivery(
        subscriptionId: SubscriptionId(subscription.value),
        messageId: MessageId(message.value),
        type: type.value,
        body: body.value,
      ),
    );
  }

  static Object? _toData(WebhookDelivery data) => {
    'subscriptionId': data.subscriptionId,
    'messageId': data.messageId,
    'type': data.type,
    'body': data.body,
  };
}

/// The notice that a subscription was disabled.
final class WebhookDisabled {
  /// Makes the notice.
  const WebhookDisabled({required this.subscription, required this.at, required this.reason});

  /// The subscription before it was disabled.
  final WebhookSubscription subscription;

  /// The time that the subscription was disabled.
  final DateTime at;

  /// Why the subscription was disabled.
  final String reason;
}

/// The outgoing webhooks of an app with the dependencies [D].
///
/// Add the [webhookJobs] to the `JobRegistry` of the app. A handler records a message with `ctx.effects.webhook`. Then:
///
/// 1. The fan-out job gives each enabled subscription of the type one delivery job. The payload is
///    `{"type", "timestamp", "data"}`, and the `webhook-id` comes from the id of the fan-out job.
/// 2. The delivery job signs the payload as Standard Webhooks, with each secret of the subscription, and sends it.
///    It records each attempt. A status that is not `2xx`, a timeout, or a redirect is a failure, and the job tries
///    again with the backoff of [retry].
/// 3. If a subscription has no delivery for [disableAfter], the job disables it, and calls [onDisabled].
///
/// The target must not be a private, loopback or link-local address, unless [allowPrivateAddresses] is `true`.
final class OutgoingWebhooks<D> {
  /// Makes the webhooks of an app.
  OutgoingWebhooks({
    required this.subscriptions,
    required this.deliveries,
    WebhookPost? post,
    ResolveHost? resolve,
    this.timeout = const Duration(seconds: 10),
    this.disableAfter = const Duration(days: 5),
    this.retry = defaultRetry,
    this.allowPrivateAddresses = false,
    this.onDisabled,
    this.events = const [],
  }) : post = post ?? (allowPrivateAddresses ? httpWebhookPost : publicWebhookPost),
       resolve = resolve ?? lookUpHost;

  /// The default retry: 32 attempts, and a wait from 30 seconds to 12 hours.
  ///
  /// The jitter makes each wait between half of its delay and the full delay. Also with the shortest waits, the
  /// attempts take more than 5 days, the default of [disableAfter].
  static const defaultRetry = RetryPolicy(
    maxAttempts: 32,
    backoff: Backoff.exponential(first: Duration(seconds: 30), max: Duration(hours: 12)),
  );

  /// Gives the store of the subscriptions from the dependencies.
  final SubscriptionStore Function(D deps) subscriptions;

  /// Gives the log of the attempts from the dependencies.
  final DeliveryStore Function(D deps) deliveries;

  /// Sends one request. The default is [publicWebhookPost], or [httpWebhookPost] if [allowPrivateAddresses] is
  /// `true`.
  final WebhookPost post;

  /// Gives the addresses of a host. The default is [lookUpHost].
  final ResolveHost resolve;

  /// The time limit of one request.
  final Duration timeout;

  /// The time with no delivery after which a subscription is disabled.
  final Duration disableAfter;

  /// The attempts and the backoff of a delivery.
  final RetryPolicy retry;

  /// Whether a target can be a private, loopback or link-local address, for example in a test.
  final bool allowPrivateAddresses;

  /// Called when the delivery job disables a subscription, or `null`.
  final Future<Checked<void>> Function(WebhookDisabled notice, D deps)? onDisabled;

  /// The fan-out job.
  late final _fanOut = Job<WebhookMessage, D>(
    name: 'WebhookFanOut',
    incoming: WebhookMessage.contract,
    create: (deps) => _FanOut(this, deps),
  );

  /// The delivery job.
  late final _deliver = Job<WebhookDelivery, D>(
    name: 'DeliverWebhook',
    incoming: WebhookDelivery.contract,
    create: (deps) => _Deliver(this, deps),
    retry: retry,
    timeout: timeout * 2,
  );

  /// The events of the app, each with the contract of its data.
  ///
  /// The [webhookRoutes] give an outbox route for each event. An event type that is not in this list can still go out
  /// with `ctx.effects.webhook`, but no tool can show it.
  final List<WebhookEvent<Object>> events;

  /// Gives `null` if the [url] can get a webhook, or the reason that it cannot.
  Future<String?> refusal(Uri url) async {
    if (url.scheme != 'https' && url.scheme != 'http') return 'the scheme ${url.scheme} is not http or https';
    if (allowPrivateAddresses) return null;
    return switch (await resolve(url.host)) {
      Fail() => 'the host ${url.host} has no address',
      Pass(value: final addresses) when addresses.isEmpty => 'the host ${url.host} has no address',
      Pass(value: final addresses) =>
        addresses.every(isPublicAddress) ? null : 'the host ${url.host} is a private address',
    };
  }
}

/// Gives the two jobs of [webhooks]: the fan-out of each message, and the delivery to each subscription.
///
/// Add them to the `JobRegistry` of the app.
List<Job<Object?, D>> webhookJobs<D>(OutgoingWebhooks<D> webhooks) => [webhooks._fanOut, webhooks._deliver];

/// Gives an outbox route for each of the events of [webhooks]. Add the routes to the `EffectRegistry` of the app.
///
/// A handler then records the value of an event with `ctx.effects.record(value)`. After the commit, the relay
/// enqueues the fan-out job in the [store], with the effect id as the job id. Thus a second delivery of the effect
/// does not send the event two times.
List<EffectRoute<D>> webhookRoutes<D>(OutgoingWebhooks<D> webhooks, {required JobStore Function(D deps) store}) => [
  for (final event in webhooks.events) event._route(webhooks._fanOut, store),
];

/// Records outgoing webhooks.
extension WebhookEffects on Effects {
  /// Records a message of the [type] with the [data], for the subscriptions of the [webhooks].
  ///
  /// The [data] must be Data, for example the result of `ProductChanged.contract.encode(event)`. The JSON codec of
  /// cadence writes it, so a timestamp, bytes and a decimal become text, as in a JSON response. If the codec cannot
  /// write the [data], the request fails with the issue of the codec when it settles.
  void webhook<D>(OutgoingWebhooks<D> webhooks, String type, Object? data) => record(switch (StoredData.toText(data)) {
    Pass(value: final text) => EnqueueJob.of(webhooks._fanOut, WebhookMessage(type: type, data: text)),
    Fail(:final issues) => EnqueueJob.refused(webhooks._fanOut, issues),
  });
}
