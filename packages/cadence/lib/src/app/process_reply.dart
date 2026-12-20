part of 'app.dart';

/// The steps of [_Process] that call the handler, encode the reply and send the response.
extension _ReplySteps<R, D> on _Process<R, D> {
  /// Runs the handler, and makes the response of its reply.
  Future<Handled> _reply() async {
    if (await _handleHalt() ?? _replyHalt() case final handled?) return handled;
    final terminal = switch (replied.terminal) {
      Node.toContent => _visitResponseNodes(responded, trace),
      final node => node,
    };
    final encoded = _encode(responded);
    switch (await _ranged(encoded, _withValidators(_withSelectedTag(encoded.response)))) {
      case Fail(:final issues):
        return gate.halt(.toContent, .fail, issues);
      case Pass(value: final response):
        return _sent(encoded, response, terminal: terminal);
    }
  }

  /// Runs the handler of an action, or the RETRIEVE phase of a resource.
  Future<Handled?> _handleHalt() async {
    switch (handler) {
      case final ActionHandler<Object?> action:
        replied = _repliedBy(.handle, await action.handle(content.incoming, ctx));
        return null;
      case final ResourceHandler<Object?, Object?> resource:
        return _retrieveHalt(resource);
      case final SocketHandler<Object?, Object?, Object?> socket:
        return _openHalt(socket);
    }
  }

  /// Opens a socket: checks the upgrade and the limit of the sockets, runs `onOpen`, and makes the connection.
  ///
  /// An adapter that can upgrade a socket gives the connection id in `RequestMeta.connectionId`. If there is no id,
  /// the adapter cannot upgrade, for example `toShelf` or dart_frog. Then the open gets `501` and `onOpen` does not
  /// run. The reply is `101`. The engine stores the connection after the answer, only if the final response is `101`.
  /// Thus a rollback or a change of the response leaves no connection in the store.
  Future<Handled?> _openHalt(SocketHandler<Object?, Object?, Object?> handler) async {
    if (!_asksUpgrade(request)) return gate.halt(.handle, .fail, Issues.single(const UpgradeRequired()));
    if (request.meta.connectionId == null) return gate.halt(.handle, .fail, _cannotUpgrade(request));
    if (_tooManySockets() case final issues?) return gate.halt(.handle, .fail, issues);
    final Map<String, Object?> data;
    switch (await handler.onOpen(content.incoming, ctx)) {
      case Fail(:final issues):
        return gate.halt(.handle, .fail, issues);
      case Pass(:final value):
        data = value;
    }
    connection = SocketConnection.of(
      ctx.connectionId!,
      endpoint: endpoint.name,
      openedAt: app.clock.now(),
      identity: identity,
      data: data,
    );
    trace.note('socket.connection', connection.id);
    replied = _repliedBy(.handle, Reply.status(101, Payload.empty));
    return null;
  }

  /// Gives the `503` of an open if the process has more than `SocketLimits.connections` sockets, else `null`.
  ///
  /// The adapter reserves the id of the open before the engine runs, so the ids contain this open.
  Issues? _tooManySockets() {
    final limits = app.security.limits;
    final max = limits.sockets.connections;
    final open = switch (app.socketSender) {
      final LocalSockets sockets => sockets.ids.length,
      _ => 0,
    };
    if (max == null || open <= max) return null;
    trace.note('sockets.limit', max);
    return Issues.single(Unavailable(retryAfter: limits.inFlightRetryAfter));
  }

  /// The issue of an open through an adapter that cannot upgrade a socket.
  static Issues _cannotUpgrade(RawRequest request) => Issues.single(
    NotImplemented(request.method.value),
    hint: const Because(
      'The adapter of the app cannot open a socket. Serve the app with serveShelf, the cadence server, relic or '
      'Lambda.',
    ),
  );

  /// The RETRIEVE phase: loads the resource, and runs the handler of the result.
  Future<Handled?> _retrieveHalt(ResourceHandler<Object?, Object?> handler) async {
    switch (await handler.load(content.incoming, ctx)) {
      case LookupFailed(:final issues):
        return gate.halt(.missing, .fail, issues);
      case Missing(:final kind?):
        return gate.halt(.missing, .yes, Issues.single(kind));
      case Missing():
        return _missingHalt(handler);
      case final Moved<Object?> moved:
        trace.visit(.missing, .no);
        replied = _movedReply(moved);
        return null;
      case GoneLookup(:final kind):
        trace.visit(.missing, .no);
        return gate.halt(.gonePermanently, .yes, Issues.single(kind ?? const Gone('resource')));
      case Found(:final value):
        trace.visit(.missing, .no);
        return _foundHalt(handler, value);
    }
  }

  /// Runs the handler of a resource that is not there.
  ///
  /// `If-Match` needs a current representation, so a resource that is not there fails it (RFC 9110).
  Future<Handled?> _missingHalt(ResourceHandler<Object?, Object?> handler) async {
    trace.visit(.missing, .yes);
    if (_has(request, 'if-match')) return gate.halt(.hasIfMatch, .fail, _preconditionFailed('If-Match'));
    replied = _repliedBy(.handleMissing, await handler.handleMissing(content.incoming, ctx));
    return null;
  }

  /// Checks the access to the found [value] and the PRECONDITION phase, and runs the handler of the found resource.
  ///
  /// A selection of fields is another representation, so it has another entity tag.
  Future<Handled?> _foundHalt(ResourceHandler<Object?, Object?> handler, Object? value) async {
    if (await _gate(() => handler.ensureAuthorizedFor(content.incoming, value, ctx)) case final issues?) {
      return gate.halt(.isForbidden, .fail, issues);
    }
    final etag = switch (handler.etag(value)) {
      final tag? => selected.etag(tag),
      null => null,
    };
    final resource = (etag: etag, lastModified: handler.lastModified(value));
    final validators = _validators(etag, resource.lastModified);
    if (_conditionalHalt(resource, validators) case final handled?) return handled;
    final reply = await handler.handleFound(content.incoming, value, ctx);
    replied = _repliedBy(.handleFound, reply, validators: validators);
    return null;
  }

  /// The PRECONDITION phase: `If-Match`, then `If-None-Match`. A match of `If-None-Match` gives a `304`.
  Handled? _conditionalHalt(_Version resource, Headers validators) {
    if (_ifMatch(trace, request, resource) case (final node, final issues)?) {
      return gate.halt(node, .fail, issues);
    }
    return switch (_ifNoneMatch(trace, request, resource)) {
      (final node, final Issues issues)? => gate.halt(node, .fail, issues),
      (final node, _)? => _notModified(node, validators, trace),
      null => null,
    };
  }

  /// Refuses a `Reject` of the handler, and a reply in a version that the request did not ask for.
  Handled? _replyHalt() {
    final (:reply, :node, terminal: _, validators: _) = replied;
    switch (reply) {
      case Reject(:final issues, :final status):
        return gate.halt(node, .fail, issues, status: status);
      case Respond():
        trace.visit(node, .pass);
        responded = reply;
    }
    if (_versionMismatch(endpoint, reply, ctx.version) case final issues?) {
      return gate.halt(.toContent, .fail, issues);
    }
    return _signHalt(reply);
  }

  /// Signs the cursors of a page in [reply], and adds the `Link` header.
  Handled? _signHalt(Reply reply) {
    if (reply case Respond(payload: final Paged<Object?> paged, :final headers)) {
      switch (app._signPage(paged, request, ctx)) {
        case Fail(:final issues):
          return gate.halt(.toContent, .fail, issues);
        case Pass(value: (final payload, final link)):
          sent = Reply.ok(payload, headers: link == null ? headers : headers.set('link', link));
          return null;
      }
    }
    sent = reply;
    return null;
  }

  /// Encodes the [sent] reply. The fields of a page are in its items.
  EncodedReply _encode(Respond reply) => app._encoder.encode(
    sent,
    accept: accept,
    requestId: request.meta.requestId,
    messages: app._languageOf(request).$2,
    streamFailed: (issues) => app._logStreamFailed(issues, request, endpoint),
    fields: SelectedFields(selected.paths, excluded: selected.excluded, inItems: reply.payload is Paged<Object?>),
  );

  /// Gives the selected fields their own entity tag. The handler can give the entity tag of the whole resource.
  RawResponse _withSelectedTag(RawResponse response) {
    if (!response.isSuccess || selected.isAll) return response;
    final etag = response.headers.first('etag');
    if (etag == null) return response;
    return RawResponse(
      status: response.status,
      headers: response.headers.set('etag', selected.etag(etag)),
      body: response.body,
    );
  }

  /// Adds the validators of the loaded resource to a success of `GET` or `HEAD`.
  ///
  /// A success of another method, for example `PUT`, can change the resource. Then the validators of the loaded
  /// resource are old. A handler that changes the resource sets the new ones.
  RawResponse _withValidators(RawResponse response) {
    final method = request.method;
    if (!response.isSuccess || (method != HttpMethod.get && method != HttpMethod.head)) return response;
    var result = response;
    for (final name in ['etag', 'last-modified']) {
      if (replied.validators.first(name) case final value? when !result.headers.contains(name)) {
        result = RawResponse(status: result.status, headers: result.headers.add(name, value), body: result.body);
      }
    }
    return result;
  }

  /// Answers `Range` for a download. The conditional requests ran before this step, so a `304` or a `412` stopped.
  Future<Checked<RawResponse>> _ranged(EncodedReply encoded, RawResponse response) async {
    if (sent case Respond(:final RawPayload payload) when encoded.issues == null) {
      return (await answerRange(request, response, payload)).map((value) {
        final (ranged, note) = value;
        if (note != null) trace.note('range', note);
        return ranged;
      });
    }
    return Pass(response);
  }

  /// Gives the [claim] with the response to keep to `claimed`, if the [response] can be kept.
  void _keep(_KeyClaim claim, EncodedReply encoded, RawResponse response) {
    if (_storable(endpoint, sent, encoded: encoded, sent: response) case final kept?) {
      claimed?.call(claim.withResponse(kept));
    }
  }

  /// Logs a sent violation, stores the response of the idempotency key, and gives the `Handled` of the [response].
  Handled _sent(EncodedReply encoded, RawResponse response, {required Node terminal}) {
    if (encoded.logged case final logged?) app._logSent(request, trace, logged, endpoint: endpoint);
    final ok = encoded.issues == null;
    if (claim case final claim? when ok) _keep(claim, encoded, response);
    trace.visit(.toContent, ok ? .pass : .fail, issues: encoded.issues);
    return Handled(
      response,
      trace.finish(status: response.status, terminalNode: ok ? terminal : .toContent),
      streamed: encoded.streamed,
      socket: handler is SocketHandler && response.status == 101 ? connection : null,
    );
  }
}
