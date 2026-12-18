part of 'app.dart';

/// Gives `Access.freshAuth` if at [now] the authentication of [identity] is older than it, or has no time. Else `null`.
///
/// The caller must authenticate again (RFC 9470). The engine checks this before the scopes, because a newer
/// credential can also have other scopes.
Duration? _stale(Access access, Identity identity, {required DateTime now}) {
  final maxAge = access.freshAuth;
  if (maxAge == null) return null;
  final at = identity.authenticatedAt;
  if (at == null || now.difference(at) > maxAge) return maxAge;
  return null;
}

/// The access issues of [identity] for [access]: the scopes that it does not have, and a kind of credential that
/// the endpoint does not accept.
List<Issue> _deniedAccess(Access access, Identity identity) => [
  if (!identity.scopes.containsAll(access.scopes))
    Issue(InsufficientScope([...access.scopes]..sort(), [...identity.scopes]..sort())),
  if (access.credentials.isNotEmpty && !access.credentials.contains(identity.kind))
    Issue(Forbidden(reason: 'credential_${identity.kind.name}')),
];

/// The steps of the SYSTEM phase that check the origin, the identity, the access and the flags.
extension _AccessSteps<R, D> on App<R, D> {
  /// The `is_authorized` node. Gives a `Fail` with the issues for `401` or `403`, or a `Pass` with the identity of
  /// the caller. The identity is `null` for an anonymous caller. The second value is the `WWW-Authenticate` values
  /// of the authenticator.
  ///
  /// The node records its answer, except a `fail`. The caller records the `fail` with the issues. If the
  /// authenticator refused a credential with `AuthenticationInvalid`, the trace gets the note `auth.reason`.
  /// Checks a write from another site (see `CrossSiteWrites`).
  ///
  /// Gives `null` if the check does not apply to the [request] and the [route]. Else gives a record with the issue,
  /// or with `null` if the request passes.
  ///
  /// The check applies to a write, and to the open of a socket, if the authenticator reads cookies.
  (Issue?,)? _crossSite(RawRequest request, Route<Object?, D> route) {
    final endpoint = route.endpoint;
    // A browser sends the cookies with the open of a WebSocket, and applies no CORS. Thus an open is checked as a write.
    if (!endpoint.isSocket && const {'GET', 'HEAD', 'OPTIONS', 'TRACE'}.contains(request.method.value)) return null;
    if (endpoint.authentication == .none || security.crossSite.exempt.contains(endpoint.name)) return null;
    final reads = route.authenticator ?? authenticator;
    // An authenticator can also implement `ReadsCookies`. The check is not always false.
    // ignore: avoid-unrelated-type-assertions
    if (reads case ReadsCookies(readsCookies: true)) return (security.crossSite.check(request, cors: security.cors),);
    return null;
  }

  Future<(Checked<Identity?>, List<String>)> _authorize(
    RawRequest request,
    TraceRecorder trace, {
    required Route<Object?, D> route,
    required D deps,
  }) async {
    final endpoint = route.endpoint;
    if (endpoint.authentication == .none) {
      trace.visit(.isAuthorized, .skipped);
      return (const Pass<Identity?>(null), const <String>[]);
    }
    final outcome = await (route.authenticator ?? authenticator).authenticate(request, deps);
    switch (outcome) {
      case Refused(:final issues, :final challenges):
        for (final issue in issues) {
          if (issue.kind case AuthenticationInvalid(:final reason)) trace.note('auth.reason', reason);
        }
        return (Fail<Identity?>(issues), challenges);
      case Anonymous(:final challenges) when endpoint.authentication == .required:
        return (Fail<Identity?>(Issues.single(const AuthenticationRequired())), challenges);
      case Anonymous():
        trace.visit(.isAuthorized, .pass);
        return (const Pass<Identity?>(null), const <String>[]);
      case Authenticated():
        return _authenticated(request, trace, outcome, endpoint: endpoint);
    }
  }

  /// Checks that the [identity] is fresh enough and has the access of the [endpoint].
  ///
  /// A stale identity gives `InsufficientUserAuthentication` with a challenge that has the maximum age.
  (Checked<Identity?>, List<String>) _checkAccess(Endpoint<Object?> endpoint, TraceRecorder trace, Identity identity) {
    if (_stale(endpoint.access, identity, now: clock.now()) case final maxAge?) {
      trace.note('auth.reason', 'stale');
      return (
        Fail<Identity?>(Issues.single(InsufficientUserAuthentication(maxAge))),
        ['Bearer error="insufficient_user_authentication", max_age=${maxAge.inSeconds}'],
      );
    }
    final denied = _deniedAccess(endpoint.access, identity);
    if (Issues.tryOf(denied) case final found?) return (Fail<Identity?>(found), const <String>[]);
    trace
      ..note('auth.subject', identity.subject)
      ..visit(.isAuthorized, .pass);
    return (Pass<Identity?>(identity), const <String>[]);
  }

  /// Writes the `ContractViolation` of a payload that the app sent with `OutgoingPolicy.logAndSend` to the log, as
  /// an error. The trace gets the note `contract.logged` with the name of the contract.
  ///
  /// The log has the codes and the pointers of the causes, but not the values.
  /// Writes the [issues] of a stream that ended with a problem item to the log, as an error.
  ///
  /// The status of the response is sent already, so the log is the only record of the failure.
  void _logStreamFailed(Issues issues, RawRequest request, Endpoint<Object?> endpoint) {
    _requestLogger(request, endpoint: endpoint).error(
      'The stream ended with a problem item.',
      fields: {
        'issues': [for (final issue in issues) '$issue'],
      },
    );
  }

  /// Writes the warnings of the [outcome] to the log, if there are some. Then checks the access of its identity.
  (Checked<Identity?>, List<String>) _authenticated(
    RawRequest request,
    TraceRecorder trace,
    Authenticated outcome, {
    required Endpoint<Object?> endpoint,
  }) {
    if (outcome.warnings case final warnings?) _logAuthWarnings(request, trace, warnings, endpoint: endpoint);
    return _checkAccess(endpoint, trace, outcome.identity);
  }

  /// Writes the [warnings] of an authentication that passed to the log, and notes their codes in the [trace].
  void _logAuthWarnings(
    RawRequest request,
    TraceRecorder trace,
    Issues warnings, {
    required Endpoint<Object?> endpoint,
  }) {
    trace.note('auth.warning', [for (final issue in warnings) issue.code].join(','));
    _requestLogger(request, endpoint: endpoint).warn(
      'The authentication passed with a failure.',
      fields: {
        'issues': [for (final issue in warnings) '$issue'],
      },
    );
  }

  void _logSent(RawRequest request, TraceRecorder trace, Issues logged, {required Endpoint<Object?> endpoint}) {
    final violation = logged.first;
    final contract = (violation.kind as ContractViolation).contract;
    trace.note('contract.logged', contract);
    _requestLogger(
      request,
      endpoint: endpoint,
    ).error(
      'The response does not agree with its contract. The app sent it.',
      fields: {
        'contract': contract,
        'causes': [for (final cause in violation.causes ?? const <Issue>[]) '$cause'],
      },
    );
  }

  /// Gives the feature flags of the request: the current snapshot of [flags], for the caller and the [endpoint].
  ///
  /// If the source fails, each flag has its fallback, and the app logs a warning. The request does not fail.
  Future<RequestFlags> _requestFlags(
    RawRequest request,
    TraceRecorder trace, {
    required Identity? identity,
    required Endpoint<Object?> endpoint,
  }) async {
    final context = FlagContext(
      subject: identity?.subject,
      tenant: identity?.tenant,
      endpoint: endpoint.name,
      requestId: request.meta.requestId,
    );
    final source = flags;
    final snapshot = source == null ? FlagSnapshot.empty : await _snapshotOf(source, request);
    return RequestFlags(snapshot, context, note: trace.note);
  }

  /// Reads the current snapshot of the [source]. If the source fails, gives the empty snapshot and logs a warning.
  Future<FlagSnapshot> _snapshotOf(FlagSource source, RawRequest request) async {
    Checked<FlagSnapshot> read;
    try {
      read = await source.read();
    } on Object catch (error, stackTrace) {
      read = Fail(Issues.single(Unexpected(error, stackTrace)));
    }
    if (read case Pass(:final value)) return value;
    _logger.warn('flags.read_failed', fields: {'requestId': request.meta.requestId, 'issues': '${read.issuesOrNull}'});
    return FlagSnapshot.empty;
  }
}
