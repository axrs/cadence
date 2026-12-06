part of 'outgoing_webhooks.dart';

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
        webhooks._deliver,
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
