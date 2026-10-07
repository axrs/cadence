/// The nodes of the decision diagram.
library;

/// A phase of the decision diagram.
enum Phase {
  /// The checks of the service and the route, before authentication.
  system,

  /// Authentication, the body and the gates.
  request,

  /// Content negotiation and idempotency.
  accept,

  /// The load of the resource.
  retrieve,

  /// The conditional request headers.
  precondition,

  /// The handler.
  process,

  /// The choice of the response.
  response,

  /// The commit or the rollback of the unit of work, after the response.
  settle,
}

/// A node of the decision diagram, or a step that cadence adds to it.
///
/// The [wireName] is the name in traces, logs and metrics, for example `is_forbidden`. The names of the diagram
/// nodes come from the diagram. The steps that cadence adds have names in the same style.
enum Node {
  /// Is the service available? If not, 503.
  isServiceAvailable(Phase.system, 'is_service_available'),

  /// Is the URI too long? If yes, 414.
  isUriTooLong(Phase.system, 'is_uri_too_long'),

  /// Are the headers too large? If yes, 431.
  areHeadersTooLarge(Phase.system, 'are_headers_too_large'),

  /// Which version of the API does the request use? Not in the diagram. 400, 410 or 422.
  resolveVersion(Phase.system, 'resolve_version'),

  /// Does the server know the method? If not, 501.
  isMethodImplemented(Phase.system, 'is_method_implemented'),

  /// Does a route have the path of the request? If not, 404. The diagram calls it "route matched".
  routeMatched(Phase.system, 'route_matched'),

  /// Is the caller over a rate limit? Not in the diagram. 429. It runs before and after authentication.
  isRateLimited(Phase.system, 'is_rate_limited'),

  /// Does the route allow the method? If not, 405.
  isMethodAllowed(Phase.system, 'is_method_allowed'),

  /// Is the method `OPTIONS`? If yes, 204.
  isMethodOptions(Phase.system, 'is_method_options'),

  /// Is the method `TRACE`? If yes and `TRACE` is off, 405.
  isMethodTrace(Phase.system, 'is_method_trace'),

  /// Did an interceptor answer without the engine? An interceptor that does not call `next` gives the response.
  intercepted(Phase.system, 'intercepted'),

  /// Is the caller authenticated, with the correct scopes? If not, 401 or 403.
  isAuthorized(Phase.request, 'is_authorized'),

  /// Is the body too large? If yes, 413.
  isContentTooLarge(Phase.request, 'is_content_too_large'),

  /// Does the endpoint accept the media type of the body? If not, 415.
  isContentTypeAccepted(Phase.request, 'is_content_type_accepted'),

  /// Can the request contract read the request? If not, 400 or 422.
  fromContent(Phase.request, 'from_content'),

  /// Does the request have the precondition header that the endpoint needs? Not in the diagram. 428.
  isPreconditionRequired(Phase.request, 'is_precondition_required'),

  /// Is the caller forbidden? If yes, 403 or 404.
  isForbidden(Phase.request, 'is_forbidden'),

  /// Does the plan of the caller include the feature? Not in the diagram. After `is_forbidden`. 402.
  isPaid(Phase.request, 'is_paid'),

  /// Does the request have an `Accept` header?
  hasAccept(Phase.accept, 'has_accept'),

  /// Does a codec agree with the `Accept` header? If not, 406.
  acceptMatches(Phase.accept, 'accept_matches'),

  /// Is the idempotency key fresh, a replay, in progress or reused? Not in the diagram. 409 or 422.
  checkIdempotency(Phase.accept, 'check_idempotency'),

  /// Does the request have an `Accept-Language` header? It never gives 406.
  hasAcceptLanguage(Phase.accept, 'has_accept_language'),

  /// Does the request have an `Accept-Encoding` header?
  hasAcceptEncoding(Phase.accept, 'has_accept_encoding'),

  /// Is the resource missing? If yes, 404.
  missing(Phase.retrieve, 'missing'),

  /// Did the resource move permanently? If yes, 301 or 308.
  movedPermanently(Phase.retrieve, 'moved_permanently'),

  /// Did the resource move for a time? If yes, 302 or 307.
  movedTemporarily(Phase.retrieve, 'moved_temporarily'),

  /// Is the resource gone? If yes, 410.
  gonePermanently(Phase.retrieve, 'gone_permanently'),

  /// Does the request have `If-Match`? A mismatch gives 412.
  hasIfMatch(Phase.precondition, 'has_if_match'),

  /// Does the request have `If-Unmodified-Since`? A later change gives 412.
  hasIfUnmodifiedSince(Phase.precondition, 'has_if_unmodified_since'),

  /// Does the request have `If-None-Match`? A match gives 304 or 412.
  hasIfNoneMatch(Phase.precondition, 'has_if_none_match'),

  /// Does the request have `If-Modified-Since`? No change gives 304.
  hasIfModifiedSince(Phase.precondition, 'has_if_modified_since'),

  /// The handler of an endpoint without a resource.
  handle(Phase.process, 'handle'),

  /// The handler of a resource that is missing, for example a `PUT` that makes it.
  handleMissing(Phase.process, 'handle_missing'),

  /// The handler of a resource that exists.
  handleFound(Phase.process, 'handle_found'),

  /// Is the work done? If not, 202.
  isDone(Phase.response, 'is_done'),

  /// Must the client see a different resource? If yes, 303.
  seeOther(Phase.response, 'see_other'),

  /// Are there more than one representation? If yes, 300.
  hasMultipleChoices(Phase.response, 'has_multiple_choices'),

  /// The encoding of the payload with the negotiated codec. 200, 201 or 204.
  toContent(Phase.response, 'to_content'),

  /// The commit or the rollback of the unit of work. Not in the diagram. 500 if the commit fails.
  settle(Phase.settle, 'settle'),

  /// Something threw, and the safety net made a 500. Not in the diagram.
  safetyNet(Phase.process, 'safety_net')
  ;

  const Node(this.phase, this.wireName);

  /// The phase of the node.
  final Phase phase;

  /// The name of the node in traces, logs and metrics.
  final String wireName;
}

/// The answer of a node.
enum Answer {
  /// The question of the node is true.
  yes,

  /// The question of the node is false.
  no,

  /// The check of the node passed.
  pass,

  /// The check of the node failed.
  fail,

  /// The node did not run, because the endpoint does not use it.
  skipped,
}
