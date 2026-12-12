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
    socket: handled.socket,
  );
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

/// Whether the [request] asks for the upgrade to a WebSocket, with the header `Upgrade: websocket`.
bool _asksUpgrade(RawRequest request) =>
    (request.header('upgrade') ?? '').split(',').any((value) => value.trim().toLowerCase() == 'websocket');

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
