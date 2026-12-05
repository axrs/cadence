part of 'app.dart';

/// Visits the nodes of the RESPONSE phase in the sequence of the diagram, and gives the node that decides the status.
///
/// The status of the [reply] gives the answers:
///
/// 1. `is_done` is `no` for a `202`, and the visits stop.
/// 2. `see_other` is `yes` for a `303`, and the visits stop.
/// 3. `has_multiple_choices` is `yes` for a `300`.
///
/// If no node stops the visits, the node is `to_content`.
Node _visitResponseNodes(Respond reply, TraceRecorder trace) {
  for (final (node, stops) in [
    (Node.isDone, reply.status == 202),
    (Node.seeOther, reply.status == 303),
    (Node.hasMultipleChoices, reply.status == 300),
  ]) {
    final answer = node == .isDone ? (stops ? Answer.no : Answer.yes) : (stops ? Answer.yes : Answer.no);
    trace.visit(node, answer);
    if (stops) return node;
  }
  return .toContent;
}

/// The headers that a replay sends again, if the response has them. The endpoint can add more with
/// `ResponseSpec.headers`.
const _replayedHeaders = {'location', 'etag', 'last-modified', 'api-version', 'content-location'};

/// The response that the store keeps for a replay, or `null` if the engine does not keep it.
///
/// The engine keeps only a `2xx`. It does not keep a `RawPayload` or a `Rendered` payload, because a replay cannot
/// encode its bytes again for another `Accept`.
StoredResponse? _storable(
  Endpoint<Object?> endpoint,
  Reply reply, {
  required EncodedReply encoded,
  required RawResponse sent,
}) {
  if (sent.status < 200 || sent.status > 299) return null;
  if (reply case Respond(payload: RawPayload() || Rendered())) return null;
  final names = {..._replayedHeaders, ...?endpoint.responses[sent.status]?.headers.map((h) => h.toLowerCase())};
  final headers = sent.headers.resetAll([
    for (final MapEntry(:key) in sent.headers.entries)
      if (!names.contains(key.toLowerCase())) key,
  ]);
  return StoredResponse(status: sent.status, headers: headers, data: encoded.data, contract: encoded.contract);
}

/// Gives the [first] issues, and each issue of [second] with a code and a pointer that [first] does not have.
///
/// A key in the body is also a field of the body contract. Thus a missing key gives one issue, not two.
Issues _withNew(Issues first, Issues second) {
  final known = {for (final issue in first) (issue.code, issue.at.pointer)};
  final added = [
    for (final issue in second)
      if (!known.contains((issue.code, issue.at.pointer))) issue,
  ];
  return switch (Issues.tryOf(added)) {
    final more? => first + more,
    null => first,
  };
}

/// Gives [issues] with the issues of [selection], the paths of `?fields=`.
Issues _withSelection(Issues issues, Checked<ChosenFields> selection) => switch (selection) {
  Fail(issues: final more) => issues + more,
  Pass() => issues,
};

/// Gives the included and the excluded paths of `?fields=` of [request]. If [endpoint] allows no path, gives none.
ChosenFields _chosenFields(RawRequest request, Endpoint<Object?> endpoint) {
  if (!endpoint.fields.isAllowed) return .whole;
  final text = decodeQuery(request.uri).valueOrNull?[FieldSelection.parameter]?.join(',');
  return endpoint.fields.select(text).valueOrNull ?? .whole;
}

/// Whether [data] has a value deeper than [limit] levels. A value in an object or a list is one level deeper.
///
/// The check does not use recursion, so a very deep value cannot overflow the stack.
bool _deeperThan(Object? data, int limit) {
  final pending = [(data, 0)];
  while (pending.isNotEmpty) {
    final (value, level) = pending.removeLast();
    final Iterable<Object?> children = switch (value) {
      Map<Object?, Object?>() => value.values,
      List<Object?>() => value,
      _ => const [],
    };
    for (final child in children) {
      if (level + 1 > limit) return true;
      pending.add((child, level + 1));
    }
  }
  return false;
}

/// The result of the `from_content` node: the parsed request, its idempotency key, and the parts that the node
/// read.
typedef _Content = ({Object? incoming, String? key, RequestParts parts});

/// The parts of a request that the `from_content` node read before the contract parses them.
typedef _RequestInput = ({
  RawRequest request,
  Map<String, String> parameters,
  Map<String, List<String>> query,
  DecodedBody? body,
});

/// Gives the content of a request from its [parsed] incoming value, its idempotency [key] and its field
/// [selection]. If one of them fails, gives the issues of all of them.
Checked<_Content> _contentOf(
  Checked<Object?> parsed,
  Checked<String?> key, {
  required Checked<ChosenFields> selection,
  required RequestParts parts,
}) {
  return switch ((parsed, key, selection)) {
    (Fail(issues: final first), Fail(issues: final second), _) => Fail(
      _withSelection(_withNew(first, second), selection),
    ),
    (Fail(:final issues), _, _) || (_, Fail(:final issues), _) => Fail(_withSelection(issues, selection)),
    (_, _, Fail(:final issues)) => Fail(issues),
    (Pass(value: final incoming), Pass(value: final key), Pass()) => Pass((
      incoming: incoming,
      key: key,
      parts: parts,
    )),
  };
}

/// Gives the [response] with the [headers] in place of its own.
RawResponse _withHeaders(RawResponse response, Headers headers) =>
    RawResponse(status: response.status, headers: headers, body: response.body);

/// Gives the value of the `Link` header of a page, or `null` if there is no [next] and no [prev] cursor.
///
/// A link is the [path] and the [query], with the new cursor and with no `offset`. The other parameters do not
/// change.
String? _pageLinks(String path, Map<String, List<String>> query, {required String? next, required String? prev}) {
  String link(String cursor, String rel) {
    final uri = Uri(path: path, queryParameters: {...query, 'cursor': cursor}..remove('offset'));
    return '<$uri>; rel="$rel"';
  }

  final links = [if (next != null) link(next, 'next'), if (prev != null) link(prev, 'prev')];
  return links.isEmpty ? null : links.join(', ');
}

/// Gives the headers of the [request], with a lowercase name for each header.
Map<String, List<String>> _headersOf(RawRequest request) {
  final headers = <String, List<String>>{};
  for (final MapEntry(:key, :value) in request.headers.entries) {
    (headers[key.toLowerCase()] ??= []).add(value);
  }
  return headers;
}

/// A key that the `check_idempotency` node claimed for a request.
///
/// The settle step completes the key with the [response] if the work commits. If the work commits with no
/// [response], or rolls back, the engine releases the key.
final class _KeyClaim {
  const _KeyClaim(this.store, this.key, this.retention, {this.response});

  final IdempotencyStore store;
  final IdempotencyScopedKey key;
  final Duration retention;

  /// The `2xx` response to keep, or `null`.
  final StoredResponse? response;

  /// Gives this claim with the [response] to keep.
  _KeyClaim withResponse(StoredResponse response) => _KeyClaim(store, key, retention, response: response);

  /// Completes the key with the [response], or releases the key if there is no [response].
  Future<Checked<void>> settle() => switch (response) {
    final response? => store.complete(key, response, retention: retention),
    null => store.release(key),
  };
}

/// Whether the success body of [endpoint] does not use a codec: a `Rendered` or a `RawPayload`.
///
/// This is true if no success response has a contract, and the endpoint has a success status with no contract that
/// is not `204`. A `204` has no body, so it does not count.
bool _repliesWithoutCodec(Endpoint<Object?> endpoint) {
  final success = [
    for (final MapEntry(key: status, :value) in endpoint.responses.entries)
      if (StatusClass.of(status) == .success) (status, value),
  ];
  final contracted = success.any((entry) => entry.$2.contract != null || entry.$2.versions.isNotEmpty);
  return !contracted && success.any((entry) => entry.$1 != 204);
}

/// Whether the [endpoint] has a stream response, and [accept] agrees with a form of the stream.
///
/// The forms are the sequence of each `SequenceCodec` of [codecs], for example NDJSON, CSV and Server-Sent Events.
/// The encoder of the response chooses the form.
bool _acceptsStream(Endpoint<Object?> endpoint, CodecRegistry codecs, AcceptHeader accept) =>
    endpoint.responses.values.any((spec) => spec.streams) &&
    [
      for (final codec in codecs.codecs)
        if (codec case final SequenceCodec sequence when codec.canEncode) sequence.sequenceType,
      CsvWriter.type,
      SseWriter.type,
    ].any((type) => accept.qualityOf(type).$1 > 0);

/// Gives the [received] exchange with the [deadline] in the meta of its request.
Exchange<R> _withDeadline<R>(Exchange<R> received, DateTime deadline) => Exchange(
  request: received.request.copyWith(meta: received.request.meta.withDeadline(deadline)),
  endpoint: received.endpoint,
  pathParameters: received.pathParameters,
  root: received.root,
  trace: received.trace,
  version: received.version,
);

/// Gives the [handled] response with the trace of [trace] made again, so that it has the steps of the settle step.
Handled _finished(
  TraceRecorder trace,
  Handled handled, {
  List<SettledEffect> effects = const [],
  Future<void> Function()? afterResponse,
}) {
  final result = handled.trace;
  return Handled(
    handled.response,
    trace.finish(status: result.status, terminalNode: result.terminalNode),
    afterResponse: afterResponse,
    effects: effects,
  );
}

/// The steps of the ACCEPT and PROCESS phases of [App].
extension _ProcessPhase<R, D> on App<R, D> {
  /// Runs the request on its [route], after the interceptors, in the unit of work of the request.
  ///
  /// If the app has a [work], the dependencies of the request are bound to a new work. If the work does not begin,
  /// the response is `503`. When the response is made, the settle step commits the work or rolls it back. If the
  /// app has no [work], the dependencies come from the `unbound` function. A route with the scope `WorkScope.none`
  /// gets no work, and its dependencies come from the `unbound` function of [work].
  ///
  /// The request must complete before its deadline. The deadline is the deadline of the runtime, or the time now
  /// plus the timeout of the endpoint, whichever comes first. If the deadline passes, the response is `504`, and
  /// the work rolls back.
  Future<Handled> _process(Exchange<R> received, Route<Object?, D> route, AcceptHeader accept) async {
    final unit = work;
    if (unit is NoUnitOfWork<R, D>) received.trace.note('work.none', unit.reason);
    final deadline = _deadline(route.endpoint, received.request.meta.deadline);
    final exchange = _withDeadline(received, deadline);
    final noWork = _noWork(route);
    if (noWork) exchange.trace.note('work.scope', WorkScope.none.name);
    if (unit == null || unit is NoUnitOfWork || noWork) {
      // `App.build` makes sure that the function exists for each request that comes here.
      final unbound = noWork ? (unit!.unbound ?? _unbound)! : _unbound!;
      return _processUnbound(exchange, route, (accept: accept, unbound: unbound, deadline: deadline));
    }
    return _processInWork(exchange, route, (accept: accept, unit: unit, deadline: deadline));
  }

  /// Runs the request with the dependencies of [at] and no unit of work, before the deadline.
  ///
  /// After the deadline, the handler can still run. Its effects do not go out.
  Future<Handled> _processUnbound(
    Exchange<R> exchange,
    Route<Object?, D> route,
    ({AcceptHeader accept, D Function(R root) unbound, DateTime deadline}) at,
  ) async {
    final (request, trace) = (exchange.request, exchange.trace);
    RequestContext? ctx;
    final processed = await _beforeDeadline(
      at.deadline,
      request,
      () => _processWith(exchange, route, at.accept, deps: at.unbound(exchange.root), opened: (opened) => ctx = opened),
    );
    final records = ctx?.effects.records ?? const <RecordedEffect>[];
    if (processed == null) {
      if (records.isNotEmpty) trace.note('effects.discarded', records.length);
      return _timedOut(request, trace, accept: at.accept, deadline: at.deadline);
    }
    if (records.isEmpty) return processed;
    return _settleUnbound(exchange, route, (handled: processed, ctx: ctx, accept: at.accept));
  }

  /// Delivers or discards the effects of a request with no unit of work. The policy still decides if the effects go
  /// out.
  Handled _settleUnbound(
    Exchange<R> exchange,
    Route<Object?, D> route,
    ({Handled handled, RequestContext? ctx, AcceptHeader accept}) done,
  ) {
    final (request, trace, ctx) = (exchange.request, exchange.trace, done.ctx);
    final records = ctx?.effects.records ?? const <RecordedEffect>[];
    final discarded = _settled(records, committed: false);
    if ((_explaining[trace] ?? false) || !_commits(route, done.handled, ctx: ctx, trace: trace)) {
      trace.note('effects.discarded', records.length);
      return _finished(trace, done.handled, effects: discarded);
    }
    if (_settler.check(.request, records) ?? _outboxWithNoWork(records) case final issues?) {
      trace.visit(.settle, .fail, issues: issues);
      final rejected = _reject(request, trace, _settleFailed, at: .settle, accept: done.accept, status: 500);
      return rejected.withEffects(discarded);
    }
    trace.note('effects.delivered', records.length);
    final settled = _settled(records, committed: true);
    final origin = _originOf(request, route, ctx: ctx, trace: trace);
    Future<void> deliver() => _deliver(exchange.root, request, settled, origin: origin);
    return _finished(trace, done.handled, effects: settled, afterResponse: deliver);
  }

  /// Gives the options of the work of the [request]: the options of the [route] over the defaults of the app.
  WorkOptions _workOptions(RawRequest request, Route<Object?, D> route) => WorkOptions.resolve(
    route: route.work,
    app: workDefaults,
    method: request.method,
    deadline: request.meta.deadline,
    now: DateTime.now().toUtc(),
  );

  /// Runs the request in a new work of the unit of [at]. If the work fails as a concurrent update, runs the
  /// request again, while the retry policy of the unit allows it.
  Future<Handled> _processInWork(
    Exchange<R> exchange,
    Route<Object?, D> route,
    ({AcceptHeader accept, UnitOfWork<R, D> unit, DateTime deadline}) at,
  ) async {
    final options = _workOptions(exchange.request, route);
    exchange.trace.note('work.options', options.toData());
    final retry = at.unit.retry;
    for (var attempt = 1; ; attempt++) {
      final (handled, again) = await _attempt(
        exchange,
        route,
        at.accept,
        unit: at.unit,
        options: options,
        deadline: at.deadline,
      );
      if (!again) return handled;
      if (attempt >= retry.attempts) return _attemptsRanOut(exchange, at.accept, retry);
      exchange.trace.note('work.retry', attempt);
      await Future<void>.delayed(retry.backoff.delay(attempt));
    }
  }

  /// Gives the `409` after the last attempt. The caller can try again later, after `Retry-After`.
  Handled _attemptsRanOut(Exchange<R> exchange, AcceptHeader accept, RetryPolicy retry) {
    final (request, trace) = (exchange.request, exchange.trace);
    final issues = Issues.single(UnitOfWork.concurrentUpdate);
    trace.visit(.settle, .fail, issues: issues);
    final rejected = _reject(request, trace, issues, at: .settle, accept: accept, status: 409);
    final seconds = (retry.backoff.max.inMilliseconds / 1000).ceil();
    final response = rejected.response;
    return Handled(
      RawResponse(
        status: response.status,
        headers: response.headers.set('Retry-After', seconds < 1 ? 1 : seconds),
        body: response.body,
      ),
      rejected.trace,
    );
  }

  /// The deadline of a request to [endpoint]: the time now plus the timeout, or the deadline of the [runtime] if
  /// it comes first.
  DateTime _deadline(Endpoint<Object?> endpoint, DateTime? runtime) {
    final own = DateTime.now().toUtc().add(security.limits.timeoutsOf(endpoint).request!);
    return runtime != null && runtime.isBefore(own) ? runtime : own;
  }

  /// Gives the result of [run], or `null` if [deadline] passes first.
  ///
  /// The engine cannot stop [run]. If [run] throws after the deadline, the app writes the exception to the log
  /// as an error after the response.
  Future<Handled?> _beforeDeadline(DateTime deadline, RawRequest request, Future<Handled> Function() run) {
    final done = Completer<Handled?>();
    final left = deadline.difference(DateTime.now().toUtc());
    final timer = Timer(left.isNegative ? .zero : left, () {
      if (!done.isCompleted) done.complete(null);
    });
    unawaited(
      run().then((handled) {
        timer.cancel();
        if (!done.isCompleted) done.complete(handled);
      }, onError: (Object error, StackTrace stackTrace) => _lateError(request, (done, timer), (error, stackTrace))),
    );
    return done.future;
  }

  /// Gives the [thrown] error to the completer of the [run], and stops its timer. If the deadline passed already,
  /// writes the error to the log.
  void _lateError(RawRequest request, (Completer<Handled?>, Timer) run, (Object, StackTrace) thrown) {
    final ((done, timer), (error, stackTrace)) = (run, thrown);
    timer.cancel();
    if (done.isCompleted) return _logThrown(request, error, stackTrace, afterResponse: true);
    done.completeError(error, stackTrace);
  }

  /// Gives the `504` response for a request that did not complete before its [deadline].
  Handled _timedOut(
    RawRequest request,
    TraceRecorder trace, {
    required AcceptHeader accept,
    required DateTime deadline,
  }) {
    final issues = Issues.single(const DeadlineExceeded(), source: .internal);
    trace
      ..note('deadline.passed', deadline.toIso8601String())
      ..visit(.handle, .fail, issues: issues);
    return _reject(request, trace, issues, at: .handle, accept: accept, status: 504);
  }

  /// Runs the REQUEST, ACCEPT and PROCESS phases of the request, with the [deps] of the request.
  Future<Handled> _processWith(
    Exchange<R> exchange,
    Route<Object?, D> route,
    AcceptHeader accept, {
    required D deps,
    void Function(RequestContext ctx)? opened,
    void Function(_KeyClaim claim)? claimed,
  }) => _Process<R, D>(this, exchange, route, accept: accept, deps: deps, opened: opened, claimed: claimed).run();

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
      final parameters = MediaType.parse(contentType!)?.parameters ?? const <String, String>{};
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
      final essence = contentType == null ? null : MediaType.parse(contentType)?.essence;
      final accepted = {for (final type in consumes) MediaType.parse(type)?.essence ?? type.toLowerCase()};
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
        return app._replay(request, trace, stored, accept: accept);
      case (_, _, final fresh):
        claim = fresh;
        if (fresh != null) claimed?.call(fresh);
        return null;
    }
  }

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

  /// The paths of `?fields=`. The parse of the request already refused a path that the endpoint does not allow.
  late final SelectedFields selected = switch (_chosenFields(request, endpoint)) {
    final chosen => SelectedFields(chosen.included, excluded: chosen.excluded),
  };

  /// The reply of the handler, with its nodes and validators. See [_Replied].
  late final _Replied replied;

  /// The reply to send: the [replied] reply, with the signed cursors of a page.
  late final Reply sent;

  /// Runs the handler of an action, or the RETRIEVE phase of a resource.
  Future<Handled?> _handleHalt() async {
    switch (handler) {
      case final ActionHandler<Object?> action:
        replied = _repliedBy(.handle, await action.handle(content.incoming, ctx));
        return null;
      case final ResourceHandler<Object?, Object?> resource:
        return _retrieveHalt(resource);
    }
  }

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

  /// The reply of the handler, if it is not a `Reject`.
  late final Respond responded;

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
    );
  }
}

/// Adds `Retry-After: 1` to [rejected] if the first request with the key still runs. The client can then send the
/// same request again soon.
Handled _retryWhenInProgress(Handled rejected, Issues issues) {
  if (issues.first.kind is! IdempotencyInProgress) return rejected;
  return Handled(
    RawResponse(
      status: rejected.response.status,
      headers: rejected.response.headers.set('Retry-After', 1),
      body: rejected.response.body,
    ),
    rejected.trace,
  );
}

/// The reply of a handler, with these values:
///
/// - `node`: the node that made the reply.
/// - `terminal`: the node that decides the status of a success.
/// - `validators`: the validators of a found resource.
typedef _Replied = ({Reply reply, Node node, Node terminal, Headers validators});

/// Gives the [_Replied] of [reply], which the [node] made.
_Replied _repliedBy(Node node, Reply reply, {Node terminal = .toContent, Headers validators = const .empty()}) =>
    (reply: reply, node: node, terminal: terminal, validators: validators);

/// Gives the [_Replied] of a resource that [moved] to another place. The redirect decides the status.
_Replied _movedReply(Moved<Object?> moved) {
  final Moved(:to, :permanent, :preserveMethod) = moved;
  final node = permanent ? Node.movedPermanently : Node.movedTemporarily;
  return _repliedBy(
    node,
    Reply.moved(to, permanent: permanent, preserveMethod: preserveMethod),
    terminal: node,
  );
}
