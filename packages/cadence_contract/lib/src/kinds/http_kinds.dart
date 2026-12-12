part of '../issue_kind.dart';

/// A body that the codec cannot decode, for example JSON with a syntax error, or a query with an escape that is not
/// UTF-8. The [format] is `query` for a query.
final class Malformed extends IssueKind {
  /// Makes the kind for the media [format], for example `json`. [offset] is the position of the error, if known.
  const Malformed(this.format, {this.offset});

  /// The public description of this kind.
  static const info = IssueInfo<Malformed>('cadence.malformed', status: 400);

  /// The media format, for example `json` or `cbor`.
  final String format;

  /// The position of the error in the body, or `null` if it is not known.
  final int? offset;

  @override
  IssueInfo<Malformed> get descriptor => info;

  @override
  IssueSource get defaultSource => .body;

  @override
  Map<String, Object?> get params => {'format': format, 'offset': ?offset};
}

/// A path in `?fields=` that the endpoint does not let a client select.
final class FieldNotSelectable extends IssueKind {
  /// Makes the kind for the [path], with the paths that the endpoint [allowed].
  const FieldNotSelectable(this.path, this.allowed);

  /// The public description of this kind.
  static const info = IssueInfo<FieldNotSelectable>('cadence.field_not_selectable', status: 400);

  /// The path that the client sent, for example `price.cost`.
  final String path;

  /// The paths that the client can select.
  final List<String> allowed;

  @override
  IssueInfo<FieldNotSelectable> get descriptor => info;

  @override
  IssueSource get defaultSource => .query;

  @override
  Map<String, Object?> get params => {'path': path, 'allowed': allowed};
}

/// A body that is larger than the [limit].
final class PayloadTooLarge extends IssueKind {
  /// Makes the kind for the limit [limit] in bytes.
  const PayloadTooLarge(this.limit);

  /// The public description of this kind.
  static const info = IssueInfo<PayloadTooLarge>('cadence.payload_too_large', status: 413);

  /// The maximum number of bytes in the body.
  final int limit;

  @override
  IssueInfo<PayloadTooLarge> get descriptor => info;

  @override
  IssueSource get defaultSource => .body;

  @override
  Map<String, Object?> get params => {'limit': limit};
}

/// A request body that stopped for longer than the [limit] between two chunks (`408`).
///
/// `Timeouts.bodyIdle` gives the limit. A client that sends a body very slowly holds a connection of the server.
final class RequestTimedOut extends IssueKind {
  /// Makes the kind for the longest time [limit] between two chunks.
  const RequestTimedOut(this.limit);

  /// The public description of this kind.
  static const info = IssueInfo<RequestTimedOut>('cadence.request_timed_out', status: 408);

  /// The longest time between two chunks of the body.
  final Duration limit;

  @override
  IssueInfo<RequestTimedOut> get descriptor => info;

  @override
  IssueSource get defaultSource => .body;

  @override
  Map<String, Object?> get params => {'limitMs': limit.inMilliseconds};
}

/// A response that is larger than the [limit] of the runtime, for example a buffered Lambda integration.
///
/// The runtime gives this kind before it sends a byte of the response. Use a streaming integration or an export job
/// for a larger response.
final class ResponseTooLarge extends IssueKind {
  /// Makes the kind for the limit [limit] in bytes.
  const ResponseTooLarge(this.limit);

  /// The public description of this kind.
  static const info = IssueInfo<ResponseTooLarge>('cadence.response_too_large', status: 413);

  /// The maximum number of bytes in the response.
  final int limit;

  @override
  IssueInfo<ResponseTooLarge> get descriptor => info;

  @override
  IssueSource get defaultSource => .internal;

  @override
  Map<String, Object?> get params => {'limit': limit};
}

/// A body with a media type that the endpoint does not accept.
final class UnsupportedMediaType extends IssueKind {
  /// Makes the kind for the media type [received] and the media types that the endpoint accepts.
  const UnsupportedMediaType(this.received, this.supported);

  /// The public description of this kind.
  static const info = IssueInfo<UnsupportedMediaType>('cadence.unsupported_media_type', status: 415);

  /// The `Content-Type` of the request, or `null` if the request has no `Content-Type`.
  final String? received;

  /// The media types that the endpoint accepts.
  final List<String> supported;

  @override
  IssueInfo<UnsupportedMediaType> get descriptor => info;

  @override
  IssueSource get defaultSource => .header;

  @override
  Map<String, Object?> get params => {'received': ?received, 'supported': supported};
}

/// A request that accepts no media type that the endpoint can give.
final class NotAcceptable extends IssueKind {
  /// Makes the kind for the `Accept` header [accept] and the media types that the endpoint can give.
  const NotAcceptable(this.accept, this.available);

  /// The public description of this kind.
  static const info = IssueInfo<NotAcceptable>('cadence.not_acceptable', status: 406);

  /// The `Accept` header of the request.
  final String accept;

  /// The media types that the endpoint can give.
  final List<String> available;

  @override
  IssueInfo<NotAcceptable> get descriptor => info;

  @override
  IssueSource get defaultSource => .header;

  @override
  Map<String, Object?> get params => {'accept': accept, 'available': available};
}

/// A request with a method that the server does not know, for example `PROPFIND`.
final class NotImplemented extends IssueKind {
  /// Makes the kind for the [method] of the request.
  const NotImplemented(this.method);

  /// The public description of this kind.
  static const info = IssueInfo<NotImplemented>('cadence.not_implemented', status: 501);

  /// The method of the request.
  final String method;

  @override
  IssueInfo<NotImplemented> get descriptor => info;

  @override
  IssueSource get defaultSource => .internal;

  @override
  Map<String, Object?> get params => {'method': method};
}

/// A request with a method that the path does not accept. The response also has the header `Allow`.
final class MethodNotAllowed extends IssueKind {
  /// Makes the kind for the [method] of the request and the methods that the path accepts.
  const MethodNotAllowed(this.method, this.allowed);

  /// The public description of this kind.
  static const info = IssueInfo<MethodNotAllowed>('cadence.method_not_allowed', status: 405);

  /// The method of the request.
  final String method;

  /// The methods that the path accepts, as in the header `Allow`.
  final List<String> allowed;

  @override
  IssueInfo<MethodNotAllowed> get descriptor => info;

  @override
  IssueSource get defaultSource => .resource;

  @override
  Map<String, Object?> get params => {'method': method, 'allowed': allowed};
}

/// A request to a socket endpoint that does not ask for the upgrade to a WebSocket (`426`).
///
/// The client must send `GET` with the headers `Upgrade: websocket` and `Connection: Upgrade`.
final class UpgradeRequired extends IssueKind {
  /// Makes the kind.
  const UpgradeRequired();

  /// The public description of this kind.
  static const info = IssueInfo<UpgradeRequired>('cadence.upgrade_required', status: 426);

  @override
  IssueInfo<UpgradeRequired> get descriptor => info;

  @override
  IssueSource get defaultSource => .header;

  @override
  Map<String, Object?> get params => const {};
}

/// The base of the kinds for the authentication and the permissions of the caller. The source is auth.
sealed class _AccessKind extends IssueKind {
  const _AccessKind();

  @override
  IssueSource get defaultSource => .auth;
}

/// A request without the credentials that the endpoint needs.
final class AuthenticationRequired extends _AccessKind {
  /// Makes the kind. [scheme] is the authentication scheme that the endpoint needs, for example `Bearer`.
  const AuthenticationRequired({this.scheme});

  /// The public description of this kind.
  static const info = IssueInfo<AuthenticationRequired>('cadence.authentication_required', status: 401);

  /// The authentication scheme, or `null` if it is not known.
  final String? scheme;

  @override
  IssueInfo<AuthenticationRequired> get descriptor => info;

  @override
  Map<String, Object?> get params => {'scheme': ?scheme};
}

/// A request with credentials that are not correct, for example a token that has expired.
final class AuthenticationInvalid extends _AccessKind {
  /// Makes the kind for the [reason].
  const AuthenticationInvalid(this.reason);

  /// The public description of this kind.
  static const info = IssueInfo<AuthenticationInvalid>('cadence.authentication_invalid', status: 401);

  /// Why the credentials are not correct, for example `expired` or `signature`. Only the logs show it.
  final String reason;

  @override
  IssueInfo<AuthenticationInvalid> get descriptor => info;

  /// Always empty. The [reason] is not in the params, because it helps an attacker.
  @override
  Map<String, Object?> get params => const {};
}

/// The caller authenticated too long ago for the endpoint (RFC 9470, step-up authentication).
///
/// The caller must authenticate again, and send a newer credential.
final class InsufficientUserAuthentication extends _AccessKind {
  /// Makes the kind. [maxAge] is the maximum age of the authentication that the endpoint accepts.
  const InsufficientUserAuthentication(this.maxAge);

  /// The public description of this kind.
  static const info = IssueInfo<InsufficientUserAuthentication>(
    'cadence.insufficient_user_authentication',
    status: 401,
  );

  /// The maximum age of the authentication.
  final Duration maxAge;

  @override
  IssueInfo<InsufficientUserAuthentication> get descriptor => info;

  @override
  Map<String, Object?> get params => {'maxAge': maxAge.inSeconds};
}

/// The credentials are correct, but the app does not know the identity that they name.
final class IdentityUnresolvable extends _AccessKind {
  /// Makes the kind.
  const IdentityUnresolvable();

  /// The public description of this kind.
  static const info = IssueInfo<IdentityUnresolvable>('cadence.identity_unresolvable', status: 403);

  @override
  IssueInfo<IdentityUnresolvable> get descriptor => info;

  @override
  Map<String, Object?> get params => const {};
}

/// The credentials do not have all the scopes that the endpoint needs.
final class InsufficientScope extends _AccessKind {
  /// Makes the kind for the scopes [required] and the scopes [granted].
  const InsufficientScope(this.required, this.granted);

  /// The public description of this kind.
  static const info = IssueInfo<InsufficientScope>('cadence.insufficient_scope', status: 403);

  /// The scopes that the endpoint needs.
  final List<String> required;

  /// The scopes that the credentials have.
  final List<String> granted;

  @override
  IssueInfo<InsufficientScope> get descriptor => info;

  @override
  Map<String, Object?> get params => {'required': required, 'granted': granted};
}

/// The caller does not have the permission for the operation.
final class Forbidden extends _AccessKind {
  /// Makes the kind. [permission] is the permission that the caller does not have, and [reason] tells why.
  const Forbidden({this.permission, this.reason});

  /// The public description of this kind.
  static const info = IssueInfo<Forbidden>('cadence.forbidden', status: 403);

  /// The permission that the caller does not have, for example `refunds.create`.
  final String? permission;

  /// The reason, for example `membership_suspended`.
  final String? reason;

  @override
  IssueInfo<Forbidden> get descriptor => info;

  @override
  Map<String, Object?> get params => {'permission': ?permission, 'reason': ?reason};
}

/// The plan of the caller does not include the feature.
final class PaymentRequired extends _AccessKind {
  /// Makes the kind. [feature] is the feature that the caller wants, and [plan] is a plan that includes it.
  const PaymentRequired({this.feature, this.plan});

  /// The public description of this kind.
  static const info = IssueInfo<PaymentRequired>('cadence.payment_required', status: 402);

  /// The feature that the caller wants, for example `refunds_api`.
  final String? feature;

  /// A plan that includes the feature.
  final String? plan;

  @override
  IssueInfo<PaymentRequired> get descriptor => info;

  @override
  Map<String, Object?> get params => {'feature': ?feature, 'plan': ?plan};
}

/// A write with a cookie that comes from a page of another site. The engine refuses it, so another site cannot
/// use the session of the user (cross-site request forgery).
///
/// [site] is the value of the request header `Sec-Fetch-Site`, for example `cross-site`. It is `null` if the header
/// `Origin` decided.
final class CrossSiteRequest extends _AccessKind {
  /// Makes the kind for the value [site] of `Sec-Fetch-Site`.
  const CrossSiteRequest({this.site});

  /// The public description of this kind.
  static const info = IssueInfo<CrossSiteRequest>('cadence.cross_site_request', status: 403);

  /// The value of `Sec-Fetch-Site`, or `null`.
  final String? site;

  @override
  IssueInfo<CrossSiteRequest> get descriptor => info;

  @override
  Map<String, Object?> get params => {'site': ?site};
}

/// A caller that is over a rate limit with a short window. The caller can try again after [retryAfter].
final class RateLimited extends _AccessKind {
  /// Makes the kind for the policy [policy], with [limit] requests in each [window].
  const RateLimited({required this.policy, required this.limit, required this.window, required this.retryAfter});

  /// The public description of this kind.
  static const info = IssueInfo<RateLimited>('cadence.rate_limited', status: 429);

  /// The name of the policy.
  final String policy;

  /// The most requests in a window.
  final int limit;

  /// The length of the window.
  final Duration window;

  /// The time until the request can pass.
  final Duration retryAfter;

  @override
  IssueInfo<RateLimited> get descriptor => info;

  /// The `window` param is an ISO 8601 duration in whole seconds, rounded up, for example `PT60S`. The `retryAfter`
  /// param is in whole seconds, rounded up.
  @override
  Map<String, Object?> get params => {
    'policy': policy,
    'limit': limit,
    'window': 'PT${wholeSeconds(window)}S',
    'retryAfter': wholeSeconds(retryAfter),
  };
}

/// A caller that used all of a quota of its plan. The client must tell the user, and must not try again soon.
final class QuotaExceeded extends _AccessKind {
  /// Makes the kind for the quota [policy] with [limit] requests. The quota starts again at [resetsAt].
  const QuotaExceeded({required this.policy, required this.limit, required this.resetsAt});

  /// The public description of this kind.
  static const info = IssueInfo<QuotaExceeded>('cadence.quota_exceeded', status: 429);

  /// The name of the policy.
  final String policy;

  /// The most requests in the window of the quota.
  final int limit;

  /// The time at which the quota starts again.
  final DateTime resetsAt;

  @override
  IssueInfo<QuotaExceeded> get descriptor => info;

  /// The `resetsAt` param is an RFC 3339 time in UTC.
  @override
  Map<String, Object?> get params => {'policy': policy, 'limit': limit, 'resetsAt': resetsAt.toUtc().toIso8601String()};
}

/// The count of whole seconds in [duration], rounded up. A wait of 0.2 seconds is 1 second.
int wholeSeconds(Duration duration) => (duration.inMicroseconds + 999999) ~/ 1000000;
