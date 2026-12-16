part of 'app.dart';

/// Runs the REQUEST, ACCEPT and PROCESS phases of one request, with the dependencies of the request.
///
/// Each phase sets the values that the next phases read, one time: [handler], [identity], [flags], [content] and
/// [claim]. A step that stops the request gives its `Handled`.
final class _Process<R, D> {
  _Process(
    this.app,
    this.exchange,
    this.route, {
    required this.accept,
    required this.deps,
    this.opened,
    this.claimed,
  }) : gate = _Gate(app, exchange.request, exchange.trace, accept: accept, dotted: false);

  final App<R, D> app;
  final Exchange<R> exchange;
  final Route<Object?, D> route;
  final AcceptHeader accept;
  final D deps;
  final void Function(RequestContext ctx)? opened;
  final void Function(_KeyClaim claim)? claimed;
  final _Gate<R, D> gate;

  late final ApiHandler<Object?> handler;
  late final Identity? identity;
  late final RequestFlags flags;
  late final _Content content;
  late final _KeyClaim? claim;

  RawRequest get request => exchange.request;
  TraceRecorder get trace => exchange.trace;
  Endpoint<Object?> get endpoint => route.endpoint;

  /// The limit of the body: the limit of the endpoint, or of the app.
  late final int bodyLimit = endpoint.maxBodyBytes ?? app.security.limits.bodyBytes;

  /// The context of the handler. The engine makes it after it reads the content.
  late final RequestContext ctx = RequestContext(
    requestId: request.meta.requestId,
    endpoint: endpoint,
    identity: identity,
    deadline: request.meta.deadline,
    headers: request.headers,
    version: exchange.version,
    effects: Effects(clock: app.clock.now),
    trace: trace,
    logger: app._requestLogger(request, endpoint: endpoint, version: exchange.version),
    flags: flags,
    connectionId: endpoint.isSocket ? ConnectionId(request.meta.connectionId ?? ulid()) : null,
  );

  /// Runs the phases in sequence, and stops at the first step that gives a `Handled`.
  Future<Handled> run() async {
    if (_crossSiteHalt() case final handled?) return handled;
    handler = route.create(deps);
    if (await _authorizeHalt() case final handled?) return handled;
    if (await _bodyHalt() case final handled?) return handled;
    if (await _contentHalt() case final handled?) return handled;
    if (await _lateRateHalt() case final handled?) return handled;
    if (_preconditionHalt() case final handled?) return handled;
    opened?.call(ctx);
    if (await _gatesHalt() case final handled?) return handled;
    if (_acceptHalt() ?? _dryRun() case final handled?) return handled;
    if (await _claimHalt() case final handled?) return handled;
    return _reply();
  }

  /// Refuses a write from another site.
  Handled? _crossSiteHalt() {
    if (app._crossSite(request, route) case (final issue,)) {
      if (issue != null) return gate.halt(.isCrossSiteWrite, .yes, Issues.of(issue));
      trace.visit(.isCrossSiteWrite, .no);
    }
    return null;
  }

  /// Finds the caller. If the caller has no authorization, gives the `Handled` with the challenges.
  Future<Handled?> _authorizeHalt() async {
    final (authorized, challenges) = await app._authorize(request, trace, route: route, deps: deps);
    switch (authorized) {
      case Fail(:final issues):
        return gate.halt(.isAuthorized, .fail, issues, challenges: challenges);
      case Pass(:final value):
        identity = value;
        return null;
    }
  }

  /// Reads the flags of the request. Refuses a route with a flag that is off, and a body that is too large.
  Future<Handled?> _bodyHalt() async {
    flags = await app._requestFlags(request, trace, identity: identity, endpoint: endpoint);
    if (endpoint.flag case final flag?) {
      if (!flags.isOn(flag)) return gate.halt(.isFeatureOn, .no, Issues.single(const NotFound('route')));
      trace.visit(.isFeatureOn, .yes);
    }
    final length = request.body.contentLength;
    if (length != null && length > bodyLimit) {
      return gate.halt(.isContentTooLarge, .yes, Issues.single(PayloadTooLarge(bodyLimit)), status: 413);
    }
    trace.visit(.isContentTooLarge, .no);
    return _contentTypeHalt(length);
  }

  /// Refuses a body with a media type that the endpoint does not consume.
  Handled? _contentTypeHalt(int? length) {
    final contentType = request.header('content-type');
    final hasBody = length == null ? contentType != null : length > 0;
    if (!hasBody || endpoint.incoming.body == .none) {
      trace.visit(.isContentTypeAccepted, .skipped);
      return null;
    }
    if (app._unsupported(contentType, endpoint.consumes) case final unsupported?) {
      return gate.halt(.isContentTypeAccepted, .no, unsupported);
    }
    trace.visit(.isContentTypeAccepted, .yes);
    return null;
  }

  /// Reads the content of the request of the [version] with the incoming contract.
  Future<Checked<_Content>> _readContent(ApiVersion version) => app._fromContent(
    request,
    endpoint,
    parameters: exchange.pathParameters,
    limit: bodyLimit,
    version: '$version',
    subject: identity?.subject,
  );

  /// Reads the content of the request with the incoming contract, and notes the deprecated parts.
  Future<Handled?> _contentHalt() async {
    final version = exchange.version;
    switch (await _readContent(version)) {
      // The client did not send the whole body. Close the connection after the `408`, as RFC 9110 tells.
      case Fail(:final issues) when issues.any((issue) => issue.kind is RequestTimedOut):
        return gate.halt(.fromContent, .fail, issues).withHeader('connection', 'close');
      case Fail(:final issues):
        return gate.halt(.fromContent, .fail, issues);
      case Pass(:final value):
        content = value;
        trace.visit(.fromContent, .pass);
        app._noteDeprecations(endpoint, trace, value.parts, version: version);
        return null;
    }
  }

  /// Applies the rate limits that need the content or the identity.
  ///
  /// A retry after a concurrent update runs this step again. The engine counts the late limits one time for each
  /// request.
  Future<Handled?> _lateRateHalt() async {
    final counted = app._lateCounted[trace] ?? false;
    app._lateCounted[trace] = true;
    if (counted) return null;
    final (rateLimits, parts) = (app.rateLimits, content.parts);
    final limits = rateLimits.of(endpoint).where((limit) => !checksEarly(limit)).toList();
    final checks = rateLimitChecks(
      limits,
      app: rateLimits,
      endpoint: endpoint,
      request: request,
      parts: parts,
      ctx: ctx,
    );
    final slots = concurrentBuckets(limits, app: rateLimits, endpoint: endpoint, request: request, ctx: ctx);
    return switch (await app._rateLimit(checks, request, trace, declared: limits.isNotEmpty, slots: slots)) {
      (final issues, final answer) => gate.halt(.isRateLimited, answer, issues),
      null => null,
    };
  }

  /// Refuses a request with no precondition, if the endpoint requires one.
  Handled? _preconditionHalt() {
    if (endpoint.preconditions == .none) {
      trace.visit(.isPreconditionRequired, .skipped);
      return null;
    }
    // An action has no current representation, so the engine cannot compare `If-Match`. A precondition would then
    // protect nothing. `App.build` cannot see the kind of handler that a factory makes, so the engine refuses it here.
    if (handler is ActionHandler) {
      final error = StateError('The endpoint ${endpoint.name} has preconditions, but its handler is an ActionHandler.');
      return gate.halt(.isPreconditionRequired, .fail, Issues.single(Unexpected(error)), status: 500);
    }
    if (_missingPrecondition(request, endpoint.preconditions) case final missing?) {
      return gate.halt(.isPreconditionRequired, .yes, missing);
    }
    trace.visit(.isPreconditionRequired, .no);
    return null;
  }

  /// Runs the gates of the handler. The gates run in this sequence: a caller with no authorization does not
  /// learn the state of the payment.
  Future<Handled?> _gatesHalt() async {
    if (await _gate(() => handler.ensureAuthorized(content.incoming, ctx)) case final issues?) {
      return gate.halt(.isForbidden, .fail, issues);
    }
    trace.visit(.isForbidden, .pass);
    if (await _gate(() => handler.ensurePaid(content.incoming, ctx)) case final issues?) {
      return gate.halt(.isPaid, .fail, issues);
    }
    trace.visit(.isPaid, .pass);
    return null;
  }

  /// The ACCEPT phase. A request with no `Accept` header accepts all media types.
  Handled? _acceptHalt() {
    if (request.header('accept') == null) {
      trace
        ..visit(.hasAccept, .no)
        ..visit(.acceptMatches, .skipped);
    } else if (_negotiate() case final handled?) {
      return handled;
    }
    _noteLanguage();
    return null;
  }

  /// Chooses the codec of the response from the `Accept` header.
  ///
  /// If no codec agrees, and the policy is not strict, the response uses the fallback codec.
  Handled? _negotiate() {
    trace.visit(.hasAccept, .yes);
    switch (app.codecs.negotiate(accept, strict: app.system.strictAccept)) {
      // A stream response has its own forms. The encoder chooses one of them.
      case Fail() when _acceptsStream(endpoint, app.codecs, accept):
        trace.visit(.acceptMatches, .yes);
      // The reply does not use a codec: a `Rendered` or a `RawPayload`. The reply encoder makes the `406` decision.
      case Fail() when _repliesWithoutCodec(endpoint):
        trace
          ..note('accept.deferred', 'the reply does not use a codec')
          ..visit(.acceptMatches, .skipped);
      case Fail(:final issues):
        return gate.halt(.acceptMatches, .no, issues);
      case Pass(:final value) when value.matched:
        trace.visit(.acceptMatches, .yes);
      case Pass(:final value):
        trace
          ..note('accept.fallback', '${value.mediaType}')
          ..visit(.acceptMatches, .no);
    }
    return null;
  }

  /// Notes the language of the messages. A language that the app does not have gives the default, never a `406`.
  void _noteLanguage() {
    if (request.header('accept-language') == null) {
      trace.visit(.hasAcceptLanguage, .no);
      return;
    }
    trace
      ..visit(.hasAcceptLanguage, .yes)
      ..note('language', app._languageOf(request).$1);
  }

  /// Stops a dry run here. A claim of a key writes to the store, and the handler can change data.
  Handled? _dryRun() {
    if (!(app._explaining[trace] ?? false)) return null;
    if (endpoint.idempotency.usesKeys) trace.visit(.checkIdempotency, .skipped);
    trace.visit(.handle, .skipped);
    return Handled(const RawResponse(status: 204), trace.finish(status: 204, terminalNode: .handle));
  }

  /// Gives the [stored] response with the types of its Data, for example a timestamp, bytes and a decimal (D153).
  ///
  /// A store keeps the Data as JSON text, so it gives texts back. The contract of the stored status reads them again.
  /// If the contract does not read them, for example after a change of the contract, the replay sends them as they
  /// are, and the trace has the note `idempotency.replay_types`.
  StoredResponse _typed(StoredResponse stored) {
    final spec = endpoint.responses[stored.status];
    final contract = spec == null || !spec.isByVersion ? spec?.contract : spec.contractFor(exchange.version);
    if (contract == null || stored.data == null) return stored;
    switch (contract.parse(stored.data)) {
      case Pass(:final value):
        return stored.withData(contract.dataOf(value));
      case Fail():
        trace.note('idempotency.replay_types', 'stored');
        return stored;
    }
  }

  /// Claims the idempotency key of the request. Gives the stored response of a key that the store already has.
  Future<Handled?> _claimHalt() async {
    final version = '${exchange.version}';
    switch (await app._checkIdempotency(
      endpoint,
      content,
      trace,
      caller: (identity: identity, deps: deps),
      version: version,
    )) {
      case (final issues?, _, _):
        return _retryWhenInProgress(gate.halt(.checkIdempotency, .fail, issues), issues);
      case (_, final stored?, _):
        return app._replay(request, trace, _typed(stored), accept: accept);
      case (_, _, final fresh):
        claim = fresh;
        if (fresh != null) claimed?.call(fresh);
        return null;
    }
  }

  /// The paths of `?fields=`. The parse of the request already refused a path that the endpoint does not allow.
  late final SelectedFields selected = switch (_chosenFields(request, endpoint)) {
    final chosen => SelectedFields(chosen.included, excluded: chosen.excluded),
  };

  /// The reply of the handler, with its nodes and validators. See [_Replied].
  late final _Replied replied;

  /// The connection that a socket handler opened. Only the open of a socket sets it.
  late final SocketConnection connection;

  /// The reply to send: the [replied] reply, with the signed cursors of a page.
  late final Reply sent;

  /// The reply of the handler, if it is not a `Reject`.
  late final Respond responded;
}
