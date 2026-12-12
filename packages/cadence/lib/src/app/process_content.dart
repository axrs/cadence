part of 'app.dart';

/// The steps of the PROCESS phase that read the content, check the idempotency key and reject a request.
extension _ContentSteps<R, D> on App<R, D> {
  /// Signs the cursors of [paged], and makes the value of the `Link` header.
  ///
  /// Each cursor is bound to the endpoint, the version, the sort and the filters of [request], and the subject of
  /// the caller. A link is the path and the query of [request], with the new cursor and with no `offset`. The other
  /// parameters do not change. If there is no next and no previous page, the link is `null`.
  Checked<(Payload, String?)> _signPage(Paged<Object?> paged, RawRequest request, RequestContext ctx) {
    // The parse step decoded the same query, so this decode passes.
    final query = decodeQuery(request.uri).valueOrNull ?? const <String, List<String>>{};
    final cursors = Cursors(
      paging,
      endpoint: ctx.endpoint.name,
      version: '${ctx.version}',
      subject: ctx.identity?.subject,
    );
    final normal = normalQuery(paged.page.request.sort, query);
    Checked<String?> sign(List<Object?>? keys, PageDirection direction) =>
        keys == null ? const Pass(null) : cursors.sign(query: normal, direction: direction, keys: keys);
    final next = sign(paged.page.next, .forward);
    final prev = sign(paged.page.prev, .backward);
    if (Issues.tryOf([...?next.issuesOrNull, ...?prev.issuesOrNull]) case final found?) return Fail(found);
    final (nextCursor, prevCursor) = (next.valueOrNull, prev.valueOrNull);
    final links = _pageLinks(request.uri.path, query, next: nextCursor, prev: prevCursor);
    return Pass((paged.signed(next: nextCursor, prev: prevCursor), links));
  }

  /// The `check_idempotency` node. Claims the idempotency key of the request in the store.
  ///
  /// The result has issues for a `409` or a `422`, a stored response for a replay, or neither if the request
  /// continues. The node records its answer, except a `fail`. The caller records the `fail` with the issues. The
  /// fingerprint has the API [version] of the exchange.
  Future<(Issues?, StoredResponse?, _KeyClaim?)> _checkIdempotency(
    Endpoint<Object?> endpoint,
    _Content content,
    TraceRecorder trace, {
    required ({Identity? identity, D deps}) caller,
    required String version,
  }) async {
    final key = content.key;
    if (key == null) {
      trace.visit(.checkIdempotency, .skipped);
      return (null, null, null);
    }
    final store = _idempotency?.call(caller.deps);
    final scoped = idempotencyScopedKeyOf(endpoint, content.parts, key, identity: caller.identity);
    if (store == null || scoped == null) {
      // `App.build` makes sure that a store and a subject exist. Thus this is an error of the app.
      return (Issues.single(const Internal()), null, null);
    }
    // The version is a part of the request. A retry with another version is another request, so it gets `422`.
    final fingerprint = idempotencyFingerprint(endpoint, content.parts, version: version);
    final claim = await store.claim(scoped, fingerprint, lease: idempotencyPolicy.lease);
    return _claimResult(
      trace,
      claim,
      endpoint: endpoint,
      fresh: () => _KeyClaim(store, scoped, endpoint.idempotency.retention),
    );
  }

  /// Gives the result of the [claim] of a key, and records the answer of the node in the [trace].
  static (Issues?, StoredResponse?, _KeyClaim?) _claimResult(
    TraceRecorder trace,
    Checked<IdempotencyClaim> claim, {
    required Endpoint<Object?> endpoint,
    required _KeyClaim Function() fresh,
  }) {
    final at = endpoint.idempotency.key.at;
    switch (claim) {
      case Fail(:final issues):
        return (issues, null, null);
      case Pass(value: Fresh()):
        trace
          ..note('idempotency', 'fresh')
          ..visit(.checkIdempotency, .pass);
        return (null, null, fresh());
      case Pass(value: Replay(:final response)):
        trace
          ..note('idempotency', 'replay')
          ..visit(.checkIdempotency, .yes);
        return (null, response, null);
      case Pass(value: InProgress()):
        return (Issues.single(const IdempotencyInProgress(), at: at), null, null);
      case Pass(value: KeyReused()):
        return (Issues.single(const IdempotencyKeyReused(), at: at), null, null);
    }
  }

  /// The response of a replay: the [stored] status, headers and Data, encoded for the `Accept` of the request.
  ///
  /// The response has `Idempotent-Replayed: true`. The handler does not run, so it records no effects.
  Handled _replay(RawRequest request, TraceRecorder trace, StoredResponse stored, {required AcceptHeader accept}) {
    var headers = stored.headers.set('Idempotent-Replayed', 'true');
    var body = EncodedBody.empty;
    if (stored.data != null || stored.contract != null) {
      final encoded = switch (codecs.negotiate(accept, strict: system.strictAccept)) {
        Pass(value: final negotiation) => negotiation.codec.encode(stored.data),
        Fail(:final issues) => Fail<EncodedBody>(issues),
      };
      switch (encoded) {
        case Fail(:final issues):
          trace.visit(.toContent, .fail, issues: issues);
          return _reject(request, trace, issues, at: .toContent, accept: accept);
        case Pass(:final value):
          body = value;
          headers = headers.reset('content-type').add('vary', 'Accept');
      }
    }
    final response = RawResponse(status: stored.status, headers: headers, body: body);
    return Handled(response, trace.finish(status: response.status, terminalNode: .checkIdempotency));
  }

  /// The `from_content` node: reads the body, decodes it, and parses the request with the incoming contract.
  ///
  /// The issues of all parts come back together. The steps are:
  ///
  /// 1. Read the body with the [limit]. A larger body gives `413`. A pause longer than `Timeouts.bodyIdle` gives
  ///    `408`.
  /// 2. If the contract has `BodyRule.none`, do not decode the body. The contract gives `UnknownField` for it.
  /// 3. Decode the body with the codec of its `Content-Type`. A body that does not decode gives `400`.
  /// 4. Parse the path [parameters], the query, the headers, the cookies and the body with the contract.
  /// 5. If the endpoint uses idempotency keys, read the key. Its issues come back with the issues of the contract.
  Future<Checked<_Content>> _fromContent(
    RawRequest request,
    Endpoint<Object?> endpoint, {
    required Map<String, String> parameters,
    required int limit,
    required String version,
    String? subject,
  }) async {
    final idle = security.limits.timeoutsOf(endpoint).bodyIdle;
    final read = await request.body.bytes(limit: limit, idle: idle);
    final body = read.andThen((bytes) => _decodedBody(request, endpoint, bytes));
    final query = body.andThen((_) => _queryOf(request));
    return switch ((body, query)) {
      (Fail(:final issues), _) || (_, Fail(:final issues)) => Fail(issues),
      (Pass(value: final body), Pass(value: final query)) => _parsedContent(
        endpoint,
        (request: request, parameters: parameters, query: query, body: body),
        (version: version, subject: subject),
      ),
    };
  }

  /// Decodes the [bytes] of the body with the codec of its `Content-Type`. An empty body gives `null`.
  ///
  /// If the contract has `BodyRule.none`, does not decode the body. The contract gives `UnknownField` for it.
  Checked<DecodedBody?> _decodedBody(RawRequest request, Endpoint<Object?> endpoint, Uint8List bytes) {
    if (bytes.isEmpty) return const Pass(null);
    if (endpoint.incoming.body == .none) return const Pass(DecodedBody(null));
    final contentType = request.header('content-type');
    return codecs.forContentType(contentType).andThen((codec) {
      final parameters = MediaType.tryParse(contentType!)?.parameters ?? const <String, String>{};
      return codec.decode(bytes, charset: parameters['charset'], parameters: parameters).andThen((value) {
        final depth = security.limits.depth;
        if (_deeperThan(value, depth)) return Fail(Issues.single(TooDeep(depth), source: .body));
        return Pass(DecodedBody(value, textOnly: codec.textOnly));
      });
    });
  }

  /// Decodes the query of the [request]. A query with more parameters than the limit gives `TooLarge`.
  ///
  /// `Uri.parse` keeps an escape such as `%FF` that is not UTF-8. Thus the decode can fail.
  Checked<Map<String, List<String>>> _queryOf(RawRequest request) => decodeQuery(request.uri).andThen((query) {
    final limit = security.limits.queryParameters;
    if (query.values.fold(0, (sum, values) => sum + values.length) <= limit) return Pass(query);
    return Fail(
      Issues.single(
        TooLarge(Bound(measure: .items, limit: limit)),
        source: .query,
      ),
    );
  });

  /// Parses the parts of the [input] with the incoming contract, reads the idempotency key, and reads the field
  /// selection. The issues of all three come back together.
  Checked<_Content> _parsedContent(
    Endpoint<Object?> endpoint,
    _RequestInput input,
    ({String version, String? subject}) cursor,
  ) {
    final query = input.query;
    final parts = RequestParts(
      path: input.parameters,
      // The engine reads `?fields=`, so the incoming contract does not see it.
      query: endpoint.fields.isAllowed ? ({...query}..remove(FieldSelection.parameter)) : query,
      headers: _headersOf(input.request),
      cookies: input.request.cookies,
      body: input.body,
    );
    final selection = endpoint.fields.isAllowed
        ? endpoint.fields.select(query[FieldSelection.parameter]?.join(','), maxIssues: contracts.maxIssues)
        : const Pass(ChosenFields.whole);
    final cursors = Cursors(paging, endpoint: endpoint.name, version: cursor.version, subject: cursor.subject);
    final parsed = endpoint.incoming.parse(parts, policy: contracts.withCursors(cursors));
    final key = idempotencyKeyFrom(endpoint.idempotency, parts, acceptBareToken: idempotencyPolicy.acceptBareToken);
    return _contentOf(parsed, key, selection: selection, parts: parts);
  }

  /// The `415` issues for the media type [contentType], or `null` if the endpoint accepts it.
  ///
  /// If the endpoint has [consumes], the media type must be one of them. A codec must also decode the media type.
  Issues? _unsupported(String? contentType, Set<String>? consumes) {
    if (consumes != null) {
      final essence = contentType == null ? null : MediaType.tryParse(contentType)?.essence;
      final accepted = {for (final type in consumes) MediaType.tryParse(type)?.essence ?? type.toLowerCase()};
      if (!accepted.contains(essence)) {
        return Issues.single(UnsupportedMediaType(contentType, [...accepted]..sort()));
      }
    }
    return codecs.forContentType(contentType).issuesOrNull;
  }

  Handled _reject(
    RawRequest request,
    TraceRecorder trace,
    Issues issues, {
    required Node at,
    required AcceptHeader accept,
    int? status,
    List<String> challenges = const [],
  }) {
    final (language, messages) = _languageOf(request);
    final encoded = _encoder.encode(
      Reply.reject(issues, status: status),
      accept: accept,
      requestId: request.meta.requestId,
      messages: messages,
    );
    var response = encoded.response;
    if (languages.isNotEmpty) response = _withHeaders(response, response.headers.set('content-language', language));
    // RFC 9110, section 11.6.1: a 401 response has a challenge for each scheme that the server accepts.
    if (response.status == 401 && challenges.isNotEmpty) {
      final headers = challenges.fold(response.headers, (headers, value) => headers.add('www-authenticate', value));
      response = _withHeaders(response, headers);
    }
    return Handled(response, trace.finish(status: response.status, terminalNode: at));
  }
}
