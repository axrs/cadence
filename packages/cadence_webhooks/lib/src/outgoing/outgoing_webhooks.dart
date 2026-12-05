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
    handle: (value, ctx, deps) async => switch (contract.encode(value)) {
      Fail(:final issues) => Fail(issues),
      Pass(value: final data) => await store(deps).enqueue(_queuedJob(fanOut, ctx, data)),
    },
  );

  /// Gives the job that sends the event [data] to the subscriptions with the [fanOut] job.
  ///
  /// The job has the id of the effect, and it is due at once.
  QueuedJob _queuedJob<D>(Job<WebhookMessage, D> fanOut, EffectContext ctx, Object? data) => QueuedJob(
    jobId: JobId(ctx.effectId),
    name: fanOut.name,
    input: WebhookMessage.contract.toData(WebhookMessage(type: type, data: jsonEncode(data))),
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
  final SubscriptionStore Function(D deps) subscriptions;

  /// Gives the log of the attempts from the dependencies.
  final DeliveryStore Function(D deps) deliveries;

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
  final Future<Checked<void>> Function(WebhookDisabled notice, D deps)? onDisabled;

  /// The fan-out job.
  late final fanOut = Job<WebhookMessage, D>(
    name: 'WebhookFanOut',
    incoming: WebhookMessage.contract,
    create: (deps) => _FanOut(this, deps),
  );

  /// The delivery job.
  late final deliver = Job<WebhookDelivery, D>(
    name: 'DeliverWebhook',
    incoming: WebhookDelivery.contract,
    create: (deps) => _Deliver(this, deps),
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
  List<EffectRoute<D>> effects({required JobStore Function(D deps) store}) => [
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
  _FanOut(this.webhooks, this.deps);

  final OutgoingWebhooks<D> webhooks;
  final D deps;

  @override
  Future<Checked<JobOutcome>> run(WebhookMessage message, JobContext ctx) async {
    final List<WebhookSubscription> targets;
    switch (await webhooks.subscriptions(deps).enabledFor(message.type)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        targets = value;
    }
    final body = _bodyOf(message, enqueuedAt: ctx.enqueuedAt);
    for (final target in targets) {
      ctx.effects.enqueue(
        webhooks.deliver,
        WebhookDelivery(
          subscriptionId: target.id,
          messageId: MessageId('msg_${ctx.jobId}'),
          type: message.type,
          body: body,
        ),
      );
    }
    return Pass(JobOutcome.done(note: '${targets.length} subscriptions'));
  }

  /// Gives the JSON body of the [message]: its type, the time [enqueuedAt] and its data.
  static String _bodyOf(WebhookMessage message, {required DateTime enqueuedAt}) => jsonEncode({
    'type': message.type,
    'timestamp': enqueuedAt.toUtc().toIso8601String(),
    'data': jsonDecode(message.data),
  });
}

/// The subscription store, the subscription and the signer of one delivery.
typedef _Target = ({SubscriptionStore store, WebhookSubscription target, StandardWebhookSigner signer});

final class _Deliver<D> extends JobHandler<WebhookDelivery> {
  _Deliver(this.webhooks, this.deps);

  final OutgoingWebhooks<D> webhooks;
  final D deps;

  @override
  Future<Checked<JobOutcome>> run(WebhookDelivery delivery, JobContext ctx) async {
    final store = webhooks.subscriptions(deps);
    final found = await store.find(delivery.subscriptionId);
    if (found case Fail(:final issues)) return Fail(issues);
    final target = found.valueOrNull;
    if (target == null || target.state == .disabled) {
      return const Pass(JobOutcome.cancelled(reason: 'the subscription is deleted or disabled'));
    }
    return switch (StandardWebhookSigner.of(target.secrets)) {
      Fail() => const Pass(JobOutcome.cancelled(reason: 'the secrets of the subscription are not correct')),
      Pass(value: final signer) => await _deliver((store: store, target: target, signer: signer), delivery, ctx),
    };
  }

  /// Sends the [delivery] to the target of [to], records the attempt, and gives the outcome of the job.
  Future<Checked<JobOutcome>> _deliver(_Target to, WebhookDelivery delivery, JobContext ctx) async {
    final started = ctx.clock.now();
    final body = utf8.encode(delivery.body);
    final headers = to.signer.headers(id: delivery.messageId, at: started, body: body);
    final sent = await _send(to.target.url, headers, body);
    final attempt = _attemptOf(delivery, ctx, target: to.target, started: started, sent: sent);
    if (await webhooks.deliveries(deps).record(attempt) case Fail(:final issues)) return Fail(issues);
    return _outcome(to.store, attempt);
  }

  /// Gives the attempt of the [delivery] to the [target] from the result that [sent] gives.
  ///
  /// Only a `2xx` status makes a delivered attempt. Each other attempt has an error.
  static WebhookAttempt _attemptOf(
    WebhookDelivery delivery,
    JobContext ctx, {
    required WebhookSubscription target,
    required DateTime started,
    required _SendResult sent,
  }) {
    final (status, error) = switch (sent) {
      _Answered(:final status) when StatusClass.of(status) == .success => (status, null),
      _Answered(:final status) => (status, 'the status $status is not 2xx'),
      _NotSent(:final reason) => (null, reason),
    };
    return WebhookAttempt(
      subscriptionId: target.id,
      messageId: delivery.messageId,
      eventType: delivery.type,
      attempt: ctx.attempt,
      at: started,
      outcome: error == null ? .delivered : .failed,
      status: status,
      error: error,
      duration: ctx.clock.now().difference(started),
    );
  }

  /// Records the outcome of the [attempt] in the [store], and gives the outcome of the job.
  ///
  /// If the subscription failed for [OutgoingWebhooks.disableAfter] or more, disables the subscription.
  Future<Checked<JobOutcome>> _outcome(SubscriptionStore store, WebhookAttempt attempt) async {
    final delivered = attempt.outcome == .delivered;
    final started = attempt.at;
    final recorded = await store.recordOutcome(attempt.subscriptionId, delivered: delivered, at: started);
    if (recorded case Fail(:final issues)) return Fail(issues);
    if (delivered) return const Pass(JobOutcome.done());
    final after = recorded.valueOrNull!;
    if (after.failingSince case final since? when !started.difference(since).isNegative) {
      if (started.difference(since) >= webhooks.disableAfter) return _disable(store, after, started);
    }
    return Fail(
      Issues.single(
        UpstreamFailed('webhook ${attempt.subscriptionId}', cause: attempt.error, upstreamStatus: attempt.status),
      ),
    );
  }

  /// Gives the status of the answer, or the reason that the request was not sent or not answered.
  Future<_SendResult> _send(Uri url, Map<String, String> headers, List<int> body) async {
    if (await webhooks.refusal(url) case final reason?) return _NotSent(reason);
    return switch (await webhooks.post(
      url,
      {...headers, 'content-type': 'application/json'},
      body,
      timeout: webhooks.timeout,
    )) {
      Pass(:final value) => _Answered(value),
      // An `Issues` always has one issue or more.
      // ignore: avoid-unsafe-collection-methods
      Fail(:final issues) => _NotSent(issues.first.code),
    };
  }

  Future<Checked<JobOutcome>> _disable(SubscriptionStore store, WebhookSubscription target, DateTime at) async {
    final reason = 'no delivery for ${webhooks.disableAfter.inHours} hours';
    if (await store.disable(target.id, at: at, reason: reason) case Fail(:final issues)) return Fail(issues);
    if (webhooks.onDisabled case final notify?) {
      if (await notify(WebhookDisabled(subscription: target, at: at, reason: reason), deps) case Fail(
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
  if (address.type == .IPv4) {
    final [a, b, ..._] = bytes;
    return !(a == 0 ||
        a == 10 ||
        (a == 100 && b >= 64 && b < 128) ||
        (a == 172 && b >= 16 && b < 32) ||
        (a == 192 && b == 168) ||
        (a == 169 && b == 254));
  }
  // An IPv6 address: the unique local addresses fc00::/7, the unspecified address, and IPv4 in IPv6 (::ffff:0:0/96).
  final [top, ..._] = bytes;
  if ((top & 0xfe) == 0xfc || bytes.every((byte) => byte == 0)) return false;
  if (bytes case [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, ...final ipv4]) {
    return isPublicAddress(InternetAddress.fromRawAddress(Uint8List.fromList(ipv4)));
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
Future<Checked<int>> httpWebhookPost(
  Uri url,
  Map<String, String> headers,
  List<int> body, {
  required Duration timeout,
}) async {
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

/// The result of one request to the target of a subscription.
sealed class _SendResult {
  const _SendResult();
}

/// The target answered with the [status].
final class _Answered extends _SendResult {
  const _Answered(this.status);

  final int status;
}

/// The request was not sent, or the target did not answer. The [reason] tells why.
final class _NotSent extends _SendResult {
  const _NotSent(this.reason);

  final String reason;
}
