part of 'reply_encoder.dart';

/// The steps of [ReplyEncoder] that encode a stream of items or a problem, and refuse an `Accept` header.
extension _ProblemSteps on ReplyEncoder {
  /// Gives the `406` problem for a request that agrees with none of the [types].
  EncodedReply _notAcceptable(_EncodeContext ctx, Iterable<MediaType> types) {
    final available = [for (final type in types) type.essence];
    return _problem(ctx, Issues.single(NotAcceptable(ctx.accept.text, available)));
  }

  /// Chooses the form of the stream for the header `Accept`, and sends the items of [payload] as a stream body.
  ///
  /// The forms are the sequence of each `SequenceCodec`, in the order of the codecs, then CSV, then Server-Sent
  /// Events. If `Accept` agrees with no form, the first form is used. With [strictAccept], the response is a 406.
  EncodedReply _stream(_EncodeContext ctx, Respond reply, StreamedPayload<Object?> payload) {
    final writers = _writers();
    final best = _choose(writers.keys, ctx.accept);
    if (best == null && strictAccept) return _notAcceptable(ctx, writers.keys);
    final writer = writers[best ?? writers.keys.first]!();
    return EncodedReply(
      RawResponse(
        status: reply.status,
        headers: ReplyEncoder._headersOf(reply).add('vary', 'Accept'),
        body: EncodedBody.stream(
          _itemsOf(ctx, writer, payload),
          contentType: '${writer.mediaType}',
          fixesMediaType: true,
        ),
      ),
      streamed: true,
    );
  }

  /// Gives the writers of the stream forms, by media type.
  Map<MediaType, ItemWriter Function()> _writers() => {
    for (final codec in codecs.codecs)
      if (codec case final SequenceCodec sequence when codec.canEncode)
        sequence.sequenceType: () => SequenceWriter(sequence),
    CsvWriter.type: CsvWriter.new,
    SseWriter.type: SseWriter.new,
  };

  /// Gives the bytes of the items of [payload], written with [writer].
  ///
  /// A comment line of Server-Sent Events keeps the connection open through a proxy.
  Stream<List<int>> _itemsOf(_EncodeContext ctx, ItemWriter writer, StreamedPayload<Object?> payload) {
    final body = streamBody(
      writer,
      payload,
      problem: (issues) => _problemData(ctx, issues, issues.status),
      requestId: ctx.requestId,
      failed: ctx.streamFailed,
    );
    if (writer is! SseWriter || payload.heartbeat <= .zero) return body;
    return withHeartbeat(payload.heartbeat, SseWriter.heartbeatBytes, body);
  }

  EncodedReply _problem(_EncodeContext ctx, Issues issues, {int? status}) {
    final resolved = status ?? issues.status;
    final data = _problemData(ctx, issues, resolved);
    final negotiation = codecs.negotiate(ctx.accept, problem: true).valueOrNull!;
    final encoded = switch (negotiation.codec) {
      final ProblemCodec codec => codec.encodeProblem(data),
      final codec => codec.encode(data),
    };
    return switch (encoded) {
      Pass(value: final body) => EncodedReply(
        RawResponse(
          status: resolved,
          headers: _problemHeaders(issues, resolved),
          body: .bytes(body.bytes ?? const [], contentType: negotiation.mediaType.toString(), fixesMediaType: true),
        ),
        issues: issues,
        negotiation: negotiation,
      ),
      // The codec cannot write the problem. Send the status with no body.
      Fail(issues: final failure) => EncodedReply(RawResponse(status: resolved), issues: issues + failure),
    };
  }

  /// Gives the Data of the problem for the [issues], with the [status].
  Object? _problemData(_EncodeContext ctx, Issues issues, int status) => Problem.toData(
    issues,
    status: status,
    requestId: ctx.requestId,
    messages: ctx.messages,
    showInternal: problems == .internal,
    namespace: namespace,
  );
}

/// Chooses the media type of [types] for [accept]: the highest quality, then the most specific range, then the
/// order of [types]. Gives `null` if `Accept` agrees with no type.
MediaType? _choose(Iterable<MediaType> types, AcceptHeader accept) {
  MediaType? best;
  var bestRank = (0.0, -1);
  for (final type in types) {
    final rank = accept.qualityOf(type);
    if (rank.$1 > 0 && (rank.$1 > bestRank.$1 || (rank.$1 == bestRank.$1 && rank.$2 > bestRank.$2))) {
      bestRank = rank;
      best = type;
    }
  }
  return best;
}

/// Whether [issues] tell that the Data of a payload does not parse with its contract.
///
/// The issue is a `ContractViolation` with causes. Without causes, `toData` did not give Data, so the encoder
/// cannot send it.
bool _mismatch(Issues issues) =>
    issues.length == 1 && issues.first.kind is ContractViolation && issues.first.causes != null;

/// Gives the headers of a problem with the [status].
///
/// RFC 9110, section 10.2.3: a `503` response can tell the client when to try again, with `Retry-After`.
Headers _problemHeaders(Issues issues, int status) {
  final headers = const Headers.empty().add('vary', 'Accept');
  final retryAfter = [
    for (final issue in issues)
      if (issue.kind case Unavailable(:final retryAfter?) || UpstreamUnavailable(:final retryAfter?)) retryAfter,
  ].firstOrNull;
  if (status != 503 || retryAfter == null) return headers;
  final seconds = (retryAfter.inMilliseconds / 1000).ceil();
  return headers.set('Retry-After', seconds < 1 ? 1 : seconds);
}
