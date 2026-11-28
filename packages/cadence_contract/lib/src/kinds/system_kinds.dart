part of '../issue_kind.dart';

// The constructors of the kinds use one rule. The thing that the issue is about is positional, for example the
// resource and the id of `NotFound('note', id: id)`. A reason or a qualifier is named, for example
// `Conflict(reason: 'concurrent_update')` and `Forbidden(permission: 'notes.write')`.

/// The base of the kinds for the state of a resource. The source is resource.
sealed class _ResourceKind extends IssueKind {
  const _ResourceKind();

  @override
  IssueSource get defaultSource => .resource;
}

/// The resource does not exist, or the caller cannot know that it exists.
final class NotFound extends _ResourceKind {
  /// Makes the kind for the type of [resource], for example `product`, and its [id], if known.
  const NotFound(this.resource, {this.id});

  /// The public description of this kind.
  static const info = IssueInfo<NotFound>('cadence.not_found', status: 404);

  /// The type of the resource.
  final String resource;

  /// The id of the resource, or `null` if it is not known.
  final String? id;

  @override
  IssueInfo<NotFound> get descriptor => info;

  @override
  Map<String, Object?> get params => {'resource': resource, 'id': ?id};
}

/// The resource existed, but it does not exist now.
final class Gone extends _ResourceKind {
  /// Makes the kind for the type of [resource] and its [id], if known.
  const Gone(this.resource, {this.id});

  /// The public description of this kind.
  static const info = IssueInfo<Gone>('cadence.gone', status: 410);

  /// The type of the resource.
  final String resource;

  /// The id of the resource, or `null` if it is not known.
  final String? id;

  @override
  IssueInfo<Gone> get descriptor => info;

  @override
  Map<String, Object?> get params => {'resource': resource, 'id': ?id};
}

/// The request does not agree with the current state of the resource.
final class Conflict extends _ResourceKind {
  /// Makes the kind. [reason] tells why, for example `concurrent_update`.
  const Conflict({this.reason});

  /// The public description of this kind.
  static const info = IssueInfo<Conflict>('cadence.conflict', status: 409);

  /// The reason for the conflict, or `null` if there is no reason.
  final String? reason;

  @override
  IssueInfo<Conflict> get descriptor => info;

  @override
  Map<String, Object?> get params => {'reason': ?reason};
}

/// The endpoint needs a precondition header, but the request does not have it.
final class PreconditionRequired extends _ResourceKind {
  /// Makes the kind for the [header], for example `If-Match`.
  const PreconditionRequired(this.header);

  /// The public description of this kind.
  static const info = IssueInfo<PreconditionRequired>('cadence.precondition_required', status: 428);

  /// The name of the header that the request must have.
  final String header;

  @override
  IssueInfo<PreconditionRequired> get descriptor => info;

  @override
  Map<String, Object?> get params => {'header': header};
}

/// A precondition header does not agree with the current state of the resource.
final class PreconditionFailed extends _ResourceKind {
  /// Makes the kind for the [header], for example `If-Match`.
  const PreconditionFailed(this.header);

  /// The public description of this kind.
  static const info = IssueInfo<PreconditionFailed>('cadence.precondition_failed', status: 412);

  /// The name of the header with the precondition.
  final String header;

  @override
  IssueInfo<PreconditionFailed> get descriptor => info;

  @override
  Map<String, Object?> get params => {'header': header};
}

/// An earlier request with the same idempotency key did not complete yet.
final class IdempotencyInProgress extends _ResourceKind {
  /// Makes the kind.
  const IdempotencyInProgress();

  /// The public description of this kind.
  static const info = IssueInfo<IdempotencyInProgress>('cadence.idempotency_in_progress', status: 409);

  @override
  IssueInfo<IdempotencyInProgress> get descriptor => info;

  @override
  Map<String, Object?> get params => const {};
}

/// An earlier request used the same idempotency key with a different body.
final class IdempotencyKeyReused extends _ResourceKind {
  /// Makes the kind.
  const IdempotencyKeyReused();

  /// The public description of this kind.
  static const info = IssueInfo<IdempotencyKeyReused>('cadence.idempotency_key_reused', status: 422);

  @override
  IssueInfo<IdempotencyKeyReused> get descriptor => info;

  @override
  Map<String, Object?> get params => const {};
}

/// The base of the kinds for a system that the app calls. The source is upstream.
sealed class _UpstreamKind extends IssueKind {
  const _UpstreamKind();

  @override
  IssueSource get defaultSource => .upstream;
}

/// A call to the [service] failed.
final class UpstreamFailed extends _UpstreamKind {
  /// Makes the kind for the [service].
  ///
  /// [cause] is the failure that the client gave. [upstreamStatus] is the status that the service sent, if any.
  const UpstreamFailed(this.service, {this.cause, this.upstreamStatus});

  /// The public description of this kind.
  static const info = IssueInfo<UpstreamFailed>('cadence.upstream_failed', status: 502);

  /// The name of the service, for example `payments`.
  final String service;

  /// The failure that the client gave, or `null`. Only the logs show it.
  final Object? cause;

  /// The status that the service sent, or `null` if the service sent no response.
  final int? upstreamStatus;

  @override
  IssueInfo<UpstreamFailed> get descriptor => info;

  /// The [cause] is not in the params, because it can contain secrets.
  @override
  Map<String, Object?> get params => {'service': service, 'upstreamStatus': ?upstreamStatus};
}

/// A call to the [service] did not complete in time.
final class UpstreamTimedOut extends _UpstreamKind {
  /// Makes the kind for the [service].
  const UpstreamTimedOut(this.service);

  /// The public description of this kind.
  static const info = IssueInfo<UpstreamTimedOut>('cadence.upstream_timeout', status: 504);

  /// The name of the service.
  final String service;

  @override
  IssueInfo<UpstreamTimedOut> get descriptor => info;

  @override
  Map<String, Object?> get params => {'service': service};
}

/// The [service] cannot accept calls now: it gave `429` or `503`, or a circuit breaker stops the calls to it.
///
/// The response is `503`. If [retryAfter] is not `null`, the response has the header `Retry-After`. The relay of
/// the outbox and the job runner try again after this kind.
final class UpstreamUnavailable extends _UpstreamKind {
  /// Makes the kind for the [service]. [retryAfter] is the time to wait before the next call, if known.
  const UpstreamUnavailable(this.service, {this.retryAfter});

  /// The public description of this kind.
  static const info = IssueInfo<UpstreamUnavailable>('cadence.upstream_unavailable', status: 503);

  /// The name of the service.
  final String service;

  /// The time to wait, or `null` if it is not known.
  final Duration? retryAfter;

  @override
  IssueInfo<UpstreamUnavailable> get descriptor => info;

  /// The `retryAfter` param is in whole seconds, rounded up, with a minimum of 1. The header `Retry-After` has the
  /// same value.
  @override
  Map<String, Object?> get params => {
    'service': service,
    'retryAfter': ?switch (retryAfter) {
      final wait? => wholeSeconds(wait) < 1 ? 1 : wholeSeconds(wait),
      null => null,
    },
  };
}

/// The deadline of the request passed before a call to another system completed.
///
/// The engine also gives this kind, with the source `internal`, if the request does not complete before its own
/// deadline.
final class DeadlineExceeded extends _UpstreamKind {
  /// Makes the kind.
  const DeadlineExceeded();

  /// The public description of this kind.
  static const info = IssueInfo<DeadlineExceeded>('cadence.deadline_exceeded', status: 504);

  @override
  IssueInfo<DeadlineExceeded> get descriptor => info;

  @override
  Map<String, Object?> get params => const {};
}

/// The service cannot accept requests now, for example during maintenance or an overload.
final class Unavailable extends IssueKind {
  /// Makes the kind. [retryAfter] is the time to wait before the caller tries again, if known.
  const Unavailable({this.retryAfter});

  /// The public description of this kind.
  static const info = IssueInfo<Unavailable>('cadence.unavailable', status: 503);

  /// The time to wait, or `null` if it is not known.
  final Duration? retryAfter;

  @override
  IssueInfo<Unavailable> get descriptor => info;

  @override
  IssueSource get defaultSource => .internal;

  /// The `retryAfter` param is in whole seconds, rounded up, with a minimum of 1. The header `Retry-After` has the
  /// same value.
  @override
  Map<String, Object?> get params => {
    'retryAfter': ?switch (retryAfter) {
      final wait? => wholeSeconds(wait) < 1 ? 1 : wholeSeconds(wait),
      null => null,
    },
  };
}
