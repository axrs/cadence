/// Outgoing webhooks: a handler records a message, and two jobs sign and send it to each subscription.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '../standard_webhooks.dart';
import 'webhook_store.dart';

/// Sends a `POST` of the [body] with the [headers] to the [url], and gives the status of the response.
///
/// The function must not follow a redirect. If the endpoint does not answer in the [timeout], give a `Fail`.
typedef WebhookPost =
    Future<Checked<int>> Function(Uri url, Map<String, String> headers, List<int> body, Duration timeout);

/// Gives the addresses of the [host].
typedef ResolveHost = Future<Checked<List<InternetAddress>>> Function(String host);

/// An event that the app sends to the webhook subscriptions of its [type], with the [contract] of its data.
///
/// Give each event to `OutgoingWebhooks.events`. Then a handler records a value of the type [E] as an effect, and
/// the AsyncAPI document of `cadence openapi --asyncapi` shows the event with the schema of its contract:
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
  EffectRoute<D> _route<D>(Job<WebhookMessage, D> fanOut, JobStore Function(D dependencies) store) =>
      EffectRoute.outbox<E, D>(
        contract,
        name: type,
        handle: (value, ctx, dependencies) async {
          final Object? data;
          switch (contract.encode(value)) {
            case Fail(:final issues):
              return Fail(issues);
            case Pass(:final value):
              data = value;
          }
          return store(dependencies).enqueue(
            QueuedJob(
              jobId: ctx.effectId,
              name: fanOut.name,
              input: WebhookMessage.contract.toData(WebhookMessage(type: type, data: jsonEncode(data))),
              enqueuedAt: ctx.recordedAt,
              dueAt: ctx.recordedAt,
              queue: fanOut.queue.name,
              requestId: ctx.requestId,
              traceId: ctx.traceId,
              traceparent: ctx.traceparent,
            ),
          );
        },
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

  static Checked<WebhookMessage> _read(ObjectReader f) {
    final type = f.required('type', const TextRule(minLength: 1, maxLength: 200));
    final data = f.required('data', const TextRule());
    return f.build(() => WebhookMessage(type: type.value, data: data.value));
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
  final String subscriptionId;

  /// The `webhook-id` of the message.
  final String messageId;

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

  static Checked<WebhookDelivery> _read(ObjectReader f) {
    final subscription = f.required('subscriptionId', const TextRule(minLength: 1));
    final message = f.required('messageId', const TextRule(minLength: 1));
    final type = f.required('type', const TextRule(minLength: 1));
    final body = f.required('body', const TextRule());
    return f.build(
      () => WebhookDelivery(
        subscriptionId: subscription.value,
        messageId: message.value,
        type: type.value,
        body: body.value,
      ),
    );
  }

  static Object? _toData(WebhookDelivery d) => {
    'subscriptionId': d.subscriptionId,
    'messageId': d.messageId,
    'type': d.type,
    'body': d.body,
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
/// Add [jobs] to the `JobRegistry` of the app. A handler records a message with `ctx.effects.webhook`. Then:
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
  }) : post = post ?? httpWebhookPost,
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
  final SubscriptionStore Function(D dependencies) subscriptions;

  /// Gives the log of the attempts from the dependencies.
  final DeliveryStore Function(D dependencies) deliveries;

  /// Sends one request. The default is [httpWebhookPost].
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
  final Future<Checked<void>> Function(WebhookDisabled notice, D dependencies)? onDisabled;

  /// The fan-out job.
  late final fanOut = Job<WebhookMessage, D>(
    name: 'WebhookFanOut',
    incoming: WebhookMessage.contract,
    create: (dependencies) => _FanOut(this, dependencies),
  );

  /// The delivery job.
  late final deliver = Job<WebhookDelivery, D>(
    name: 'DeliverWebhook',
    incoming: WebhookDelivery.contract,
    create: (dependencies) => _Deliver(this, dependencies),
    retry: retry,
    timeout: timeout * 2,
  );

  /// The jobs to add to the `JobRegistry` of the app.
  List<Job<Object?, D>> get jobs => [fanOut, deliver];

  /// The events of the app, each with the contract of its data.
  ///
  /// The [effects] give an outbox route for each event. An event type that is not in this list can still go out
  /// with `ctx.effects.webhook`, but no tool can show it.
  final List<WebhookEvent<Object>> events;

  /// Gives an outbox route for each of the [events]. Add the routes to the `EffectRegistry` of the app.
  ///
  /// A handler then records the value of an event with `ctx.effects.record(value)`. After the commit, the relay
  /// enqueues the fan-out job in the [store], with the effect id as the job id. Thus a second delivery of the effect
  /// does not send the event two times.
  List<EffectRoute<D>> effects({required JobStore Function(D dependencies) store}) => [
    for (final event in events) event._route(fanOut, store),
  ];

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

/// Records outgoing webhooks.
extension WebhookEffects on Effects {
  /// Records a message of the [type] with the [data], for the subscriptions of the [webhooks].
  ///
  /// The [data] must be Data: a `Map`, a `List`, a `String`, a number, a `bool` or `null`. Encode an event with its
  /// contract first, for example `ProductChanged.contract.encode(event)`.
  void webhook<D>(OutgoingWebhooks<D> webhooks, String type, Object? data) =>
      enqueue(webhooks.fanOut, WebhookMessage(type: type, data: jsonEncode(data)));
}

final class _FanOut<D> extends JobHandler<WebhookMessage> {
  _FanOut(this.webhooks, this.dependencies);

  final OutgoingWebhooks<D> webhooks;
  final D dependencies;

  @override
  Future<Checked<JobOutcome>> run(WebhookMessage message, JobContext ctx) async {
    final List<WebhookSubscription> targets;
    switch (await webhooks.subscriptions(dependencies).enabledFor(message.type)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        targets = value;
    }
    final body = jsonEncode({
      'type': message.type,
      'timestamp': ctx.enqueuedAt.toUtc().toIso8601String(),
      'data': jsonDecode(message.data),
    });
    for (final target in targets) {
      ctx.effects.enqueue(
        webhooks.deliver,
        WebhookDelivery(subscriptionId: target.id, messageId: 'msg_${ctx.jobId}', type: message.type, body: body),
      );
    }
    return Pass(JobOutcome.done(note: '${targets.length} subscriptions'));
  }
}

final class _Deliver<D> extends JobHandler<WebhookDelivery> {
  _Deliver(this.webhooks, this.dependencies);

  final OutgoingWebhooks<D> webhooks;
  final D dependencies;

  @override
  Future<Checked<JobOutcome>> run(WebhookDelivery delivery, JobContext ctx) async {
    final store = webhooks.subscriptions(dependencies);
    final WebhookSubscription? target;
    switch (await store.find(delivery.subscriptionId)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        target = value;
    }
    if (target == null || target.state == .disabled) {
      return const Pass(JobOutcome.cancelled(reason: 'the subscription is deleted or disabled'));
    }
    final StandardWebhookSigner signer;
    switch (StandardWebhookSigner.of(target.secrets)) {
      case Fail():
        return const Pass(JobOutcome.cancelled(reason: 'the secrets of the subscription are not correct'));
      case Pass(:final value):
        signer = value;
    }
    final started = ctx.clock.now();
    final body = utf8.encode(delivery.body);
    final (status, error) = await _send(
      target.url,
      signer.headers(id: delivery.messageId, at: started, body: body),
      body,
    );
    final delivered = status != null && status >= 200 && status < 300;
    final attempt = WebhookAttempt(
      subscriptionId: target.id,
      messageId: delivery.messageId,
      eventType: delivery.type,
      attempt: ctx.attempt,
      at: started,
      outcome: delivered ? .delivered : .failed,
      status: status,
      error: error ?? (delivered ? null : 'the status $status is not 2xx'),
      duration: ctx.clock.now().difference(started),
    );
    if (await webhooks.deliveries(dependencies).record(attempt) case Fail(:final issues)) return Fail(issues);
    final WebhookSubscription after;
    switch (await store.recordOutcome(target.id, delivered: delivered, at: started)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        after = value;
    }
    if (delivered) return const Pass(JobOutcome.done());
    if (after.failingSince case final since? when !started.difference(since).isNegative) {
      if (started.difference(since) >= webhooks.disableAfter) return _disable(store, after, started);
    }
    return Fail(Issues.single(UpstreamFailed('webhook ${target.id}', cause: attempt.error, upstreamStatus: status)));
  }

  /// Gives the status, or the reason that the request was not sent or not answered.
  Future<(int?, String?)> _send(Uri url, Map<String, String> headers, List<int> body) async {
    if (await webhooks.refusal(url) case final reason?) return (null, reason);
    return switch (await webhooks.post(url, {...headers, 'content-type': 'application/json'}, body, webhooks.timeout)) {
      Pass(:final value) => (value, null),
      Fail(:final issues) => (null, issues.first.code),
    };
  }

  Future<Checked<JobOutcome>> _disable(SubscriptionStore store, WebhookSubscription target, DateTime at) async {
    final reason = 'no delivery for ${webhooks.disableAfter.inHours} hours';
    if (await store.disable(target.id, at: at, reason: reason) case Fail(:final issues)) return Fail(issues);
    if (webhooks.onDisabled case final notify?) {
      if (await notify(WebhookDisabled(subscription: target, at: at, reason: reason), dependencies) case Fail(
        :final issues,
      )) {
        return Fail(issues);
      }
    }
    return Pass(JobOutcome.cancelled(reason: reason));
  }
}

/// Gives `true` if the [address] is a public address: not private, loopback, link-local, multicast or unspecified.
bool isPublicAddress(InternetAddress address) {
  if (address.isLoopback || address.isLinkLocal || address.isMulticast) return false;
  final bytes = address.rawAddress;
  if (address.type == InternetAddressType.IPv4) {
    final [a, b, ..._] = bytes;
    return !(a == 0 ||
        a == 10 ||
        (a == 100 && b >= 64 && b < 128) ||
        (a == 172 && b >= 16 && b < 32) ||
        (a == 192 && b == 168) ||
        (a == 169 && b == 254));
  }
  // An IPv6 address: the unique local addresses fc00::/7, the unspecified address, and IPv4 in IPv6 (::ffff:0:0/96).
  if ((bytes.first & 0xfe) == 0xfc || bytes.every((byte) => byte == 0)) return false;
  if (bytes.take(10).every((byte) => byte == 0) && bytes[10] == 0xff && bytes[11] == 0xff) {
    return isPublicAddress(InternetAddress.fromRawAddress(bytes.sublist(12)));
  }
  return true;
}

/// Gives the addresses of the [host] from the system. This function does not throw.
Future<Checked<List<InternetAddress>>> lookUpHost(String host) async {
  try {
    return Pass(await InternetAddress.lookup(host));
  } on Object catch (error) {
    return Fail(Issues.single(UpstreamFailed('dns', cause: error)));
  }
}

/// Sends a webhook with an `HttpClient` that does not follow a redirect. This function does not throw.
Future<Checked<int>> httpWebhookPost(Uri url, Map<String, String> headers, List<int> body, Duration timeout) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client.postUrl(url).timeout(timeout);
    request.followRedirects = false;
    headers.forEach(request.headers.set);
    request.contentLength = body.length;
    request.add(body);
    final response = await request.close().timeout(timeout);
    // Read the body, so that the connection closes. The status is the only result.
    await response.drain<void>().timeout(timeout);
    return Pass(response.statusCode);
  } on TimeoutException {
    return Fail(Issues.single(const UpstreamTimedOut('webhook')));
  } on Object catch (error) {
    return Fail(Issues.single(UpstreamFailed('webhook', cause: error)));
  } finally {
    client.close(force: true);
  }
}
