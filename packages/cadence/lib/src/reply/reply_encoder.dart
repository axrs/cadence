/// Changes a reply into the response that an adapter sends.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../app/security_policy.dart';
import '../codec/codec.dart';
import '../codec/codec_registry.dart';
import '../http/accept_header.dart';
import '../http/encoded_body.dart';
import '../http/headers.dart';
import '../http/media_type.dart';
import '../http/raw_response.dart';
import 'payload.dart';
import 'reply.dart';
import 'selected_fields.dart';
import 'sse_writer.dart';
import 'stream_body.dart';

/// The result of [ReplyEncoder.encode]: the [response], and the [issues] that the client does not see in full.
final class EncodedReply {
  /// Makes the result.
  const EncodedReply(
    this.response, {
    this.issues,
    this.negotiation,
    this.logged,
    this.data,
    this.contract,
    this.streamed = false,
  });

  /// The response to send.
  final RawResponse response;

  /// The issues of a failure, with the internal issues, or `null` if there is no failure.
  ///
  /// The problem in the [response] has the public form of these issues. Give the full issues to the logs.
  final Issues? issues;

  /// The codec and the media type that the negotiation chose, or `null` if there was no negotiation.
  final Negotiation? negotiation;

  /// The `ContractViolation` of a payload that the encoder sent with `OutgoingPolicy.logAndSend`, or `null`.
  ///
  /// The [response] has the payload, and [issues] is `null`. Write these issues to the log as an error.
  final Issues? logged;

  /// The Data of a `Contracted` payload before the codec encoded it, or `null`.
  ///
  /// The engine keeps it for an idempotent replay, which encodes it again for the `Accept` of the retry.
  final Object? data;

  /// The name of the contract of [data], or `null` if the payload was not `Contracted`.
  final String? contract;

  /// Whether the body is the stream of a `StreamedPayload`. The items are not read yet.
  final bool streamed;
}

/// Changes a [Reply] into a [RawResponse]. It does not throw.
///
/// The steps for a `Respond` are:
///
/// 1. If the payload is empty, send no body. If the payload is a `RawPayload`, send its bytes with no negotiation.
///    If the payload is `Rendered`, choose a media type of its renderers from `Accept`. Then send the body of that
///    renderer.
/// 2. For a `Contracted` payload, choose the codec from `Accept`.
/// 3. Make the Data with `contract.encode`. This step makes sure that the Data parses again with the contract.
///    If the Data does not parse and [outgoing] is `OutgoingPolicy.logAndSend`, send the Data. Then give the
///    `ContractViolation` in `EncodedReply.logged`.
/// 4. Encode the Data with the codec.
///
/// A `Reject`, or a failure in a step, gives a problem. The problem uses the `problemType` of the codec that
/// `Accept` chooses. If no codec agrees, the problem uses the fallback codec.
final class ReplyEncoder {
  /// Makes the encoder with the [codecs].
  ///
  /// If [strictAccept] is `true`, a `Contracted` payload that no codec can give for `Accept` is a
  /// `NotAcceptable` (406). The [outgoing] policy tells what to do with a payload that does not agree with its
  /// contract. The [messages] give the messages and the titles of the problems. The [problems] tell how much
  /// internal detail a problem shows. The [namespace] takes the place of `cadence` in the codes of the framework
  /// in a problem.
  const ReplyEncoder(
    this.codecs, {
    this.strictAccept = false,
    this.outgoing = OutgoingPolicy.fail,
    this.messages = const EnglishIssueMessages(),
    this.problems = ProblemExposure.public,
    this.namespace = Problem.defaultNamespace,
  });

  /// The codecs of the app.
  final CodecRegistry codecs;

  /// Whether a response that no codec can give for `Accept` is a 406.
  final bool strictAccept;

  /// What to do with a payload that does not agree with its outgoing contract. The default is
  /// `OutgoingPolicy.fail`.
  final OutgoingPolicy outgoing;

  /// The messages and the titles of the problems.
  final IssueMessages messages;

  /// How much detail a problem shows about an internal issue. The default is [ProblemExposure.public].
  final ProblemExposure problems;

  /// The namespace of the codes of the framework in a problem, for example `shop` for `shop.not_found`.
  final String namespace;

  /// Changes [reply] into a response for a request with the header [accept].
  ///
  /// The [requestId] goes into a problem. If you give [messages], they replace the messages of the encoder for this
  /// reply, for example for the language of the request. The encoder keeps only the [fields] of the Data of a
  /// contracted payload. This method does not throw. If all steps fail, the result
  /// is a 500 with no body.
  EncodedReply encode(
    Reply reply, {
    AcceptHeader accept = .any,
    String? requestId,
    IssueMessages? messages,
    void Function(Issues issues)? streamFailed,
    SelectedFields fields = .all,
  }) {
    final _EncodeContext ctx = (
      accept: accept,
      requestId: requestId,
      messages: messages ?? this.messages,
      streamFailed: streamFailed,
      fields: fields,
    );
    try {
      return switch (reply) {
        Respond() => _respond(ctx, reply),
        Reject(:final issues, :final status) => _problem(ctx, issues, status: status),
      };
    } on Object catch (error, stackTrace) {
      return EncodedReply(
        const RawResponse(status: 500),
        issues: Issues.single(Unexpected(error, stackTrace)),
      );
    }
  }

  EncodedReply _respond(_EncodeContext ctx, Respond reply) => switch (reply.payload) {
    EmptyPayload() => EncodedReply(RawResponse(status: reply.status, headers: _headersOf(reply))),
    RawPayload(:final body) => EncodedReply(RawResponse(status: reply.status, headers: _headersOf(reply), body: body)),
    final Rendered payload => _render(ctx, reply, payload),
    final StreamedPayload<Object?> payload => _stream(ctx, reply, payload),
    // The engine signs the cursors of a page before it calls the encoder.
    Paged() => _problem(
      ctx,
      Issues.single(const Internal(), hint: const Because('The cursors of the page are not signed.')),
    ),
    final Contracted<Object?> payload => switch (codecs.negotiate(ctx.accept, strict: strictAccept)) {
      Pass(value: final negotiation) => _contracted(ctx, reply, (payload, negotiation)),
      Fail(:final issues) => _problem(ctx, issues),
    },
  };

  /// Encodes the Data of a contracted payload with the codec of the negotiation.
  EncodedReply _contracted(_EncodeContext ctx, Respond reply, (Contracted<Object?>, Negotiation) chosen) {
    final (payload, negotiation) = chosen;
    final encoded = _encodeData(ctx.fields, negotiation.codec, payload);
    return switch (encoded.body) {
      Pass(value: final body) => EncodedReply(
        RawResponse(status: reply.status, headers: _headersOf(reply).add('vary', 'Accept'), body: body),
        negotiation: negotiation,
        logged: encoded.logged,
        data: encoded.data,
        contract: payload.contract.name,
      ),
      Fail(:final issues) => _problem(ctx, issues),
    };
  }

  /// Makes the Data of [payload] with its contract, keeps the [fields], and encodes the Data with the [codec].
  ///
  /// If the Data does not parse and [outgoing] is `OutgoingPolicy.logAndSend`, encodes the Data of `toData`. Then
  /// gives the issues in `logged`.
  ({Checked<EncodedBody> body, Issues? logged, Object? data}) _encodeData(
    SelectedFields fields,
    Codec codec,
    Contracted<Object?> payload,
  ) {
    switch (payload.contract.encode(payload.value)) {
      case Pass(:final value):
        final data = fields.keep(value);
        return (body: codec.encode(data), logged: null, data: data);
      case Fail(:final issues) when outgoing == .logAndSend && _mismatch(issues):
        // The Data did not parse, but `toData` gave Data. Thus this second call gives Data again.
        final data = fields.keep(payload.toData());
        return (body: codec.encode(data), logged: issues, data: data);
      case Fail(:final issues):
        return (body: Fail(issues), logged: null, data: null);
    }
  }

  /// Returns the headers of [reply] without `content-type` and `content-encoding`. The body sets them.
  static Headers _headersOf(Respond reply) => reply.headers.reset('content-type').reset('content-encoding');

  /// Chooses the renderer for the header `Accept`, and sends its body.
  ///
  /// The steps of the choice are the same as for the codecs. The first step is the highest quality. Then the most
  /// specific range, then the order of the renderers.
  EncodedReply _render(_EncodeContext ctx, Respond reply, Rendered payload) {
    final renderers = payload.renderers;
    if (renderers.isEmpty) {
      return _problem(ctx, Issues.single(const Required(), at: IssuePath.root / 'renderers'), status: 500);
    }
    final best = _choose(renderers.keys, ctx.accept);
    if (best == null && strictAccept) return _notAcceptable(ctx, renderers.keys);
    final type = best ?? renderers.keys.first;
    return switch (renderers[type]!()) {
      Pass(value: final body) => EncodedReply(
        RawResponse(status: reply.status, headers: _headersOf(reply).add('vary', 'Accept'), body: _typed(type, body)),
      ),
      Fail(:final issues) => _problem(ctx, issues),
    };
  }

  /// Gives the [body] with the media [type], if the body has no media type.
  static EncodedBody _typed(MediaType type, EncodedBody body) => switch (body) {
    EncodedBody(contentType: _?) => body,
    EncodedBody(:final bytes?) => .bytes(bytes, contentType: '$type', contentEncoding: body.contentEncoding),
    EncodedBody(:final stream?) => .stream(
      stream,
      contentType: '$type',
      contentEncoding: body.contentEncoding,
      length: body.length,
    ),
    _ => body,
  };

  /// Gives the `406` problem for a request that agrees with none of the [types].
  EncodedReply _notAcceptable(_EncodeContext ctx, Iterable<MediaType> types) {
    final available = [for (final type in types) type.essence];
    return _problem(ctx, Issues.single(NotAcceptable(ctx.accept.text, available)));
  }

  /// Chooses the media type of [types] for [accept]: the highest quality, then the most specific range, then the
  /// order of [types]. Gives `null` if `Accept` agrees with no type.
  static MediaType? _choose(Iterable<MediaType> types, AcceptHeader accept) {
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
        headers: _headersOf(reply).add('vary', 'Accept'),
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

  /// Whether [issues] tell that the Data of a payload does not parse with its contract.
  ///
  /// The issue is a `ContractViolation` with causes. Without causes, `toData` did not give Data, so the encoder
  /// cannot send it.
  static bool _mismatch(Issues issues) =>
      issues.length == 1 && issues.first.kind is ContractViolation && issues.first.causes != null;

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

  /// Gives the headers of a problem with the [status].
  ///
  /// RFC 9110, section 10.2.3: a `503` response can tell the client when to try again, with `Retry-After`.
  static Headers _problemHeaders(Issues issues, int status) {
    final headers = const Headers.empty().add('vary', 'Accept');
    final retryAfter = [
      for (final issue in issues)
        if (issue.kind case Unavailable(:final retryAfter?) || UpstreamUnavailable(:final retryAfter?)) retryAfter,
    ].firstOrNull;
    if (status != 503 || retryAfter == null) return headers;
    final seconds = (retryAfter.inMilliseconds / 1000).ceil();
    return headers.set('Retry-After', seconds < 1 ? 1 : seconds);
  }
}

/// The values of a request that each step of the encoder reads.
///
/// - `accept`: the header `Accept` of the request.
/// - `requestId`: the id of the request. It goes into a problem.
/// - `messages`: the messages and the titles of the problems.
/// - `streamFailed`: the function to call if a stream fails.
/// - `fields`: the fields of the Data that the encoder keeps.
typedef _EncodeContext = ({
  AcceptHeader accept,
  String? requestId,
  IssueMessages messages,
  void Function(Issues issues)? streamFailed,
  SelectedFields fields,
});
