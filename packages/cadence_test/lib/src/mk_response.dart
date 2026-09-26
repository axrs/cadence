/// The response that a test gets, with its decoded Data, its issues and its trace.
library;

import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// A response of the app in a test: the [status], the [headers], the decoded [data], the [issues] and the [trace].
///
/// Make it with [MkResponse.read]. The body is read one time, so each getter is synchronous.
final class MkResponse {
  MkResponse._(this.response, this.trace, this.bytes, this._codecs, this.effects);

  /// Reads the body of [handled], and makes the response.
  ///
  /// The [codecs] decode the body. The default is JSON only. Give the codecs of the app.
  static Future<MkResponse> read(Handled handled, {CodecRegistry? codecs}) async {
    final body = handled.response.body;
    final List<int> bytes;
    if (body.stream case final stream?) {
      bytes = [for (final chunk in await stream.toList()) ...chunk];
    } else {
      bytes = body.bytes ?? const [];
    }
    return MkResponse._(
      handled.response,
      handled.trace,
      Uint8List.fromList(bytes),
      codecs ?? CodecRegistry(const [JsonCodec()], fallback: const JsonCodec()),
      handled.effects,
    );
  }

  /// The response that the app gave. The body of a stream is in [bytes].
  final RawResponse response;

  /// The path of the request through the decision diagram.
  final DecisionTrace trace;

  /// The bytes of the body.
  final Uint8List bytes;

  /// The effects that the handler recorded, with their delivery and their state, in the sequence of the records.
  ///
  /// Match them with `isRecordedEffect`. The state of an eager effect or an `afterCommit` effect changes when the
  /// work after the response runs.
  final List<SettledEffect> effects;

  final CodecRegistry _codecs;

  /// The status.
  int get status => response.status;

  /// The headers, without the headers of the body.
  Headers get headers => response.headers;

  /// The media type of the body, or `null` if the body has no `Content-Type`.
  MediaType? get contentType => switch (response.body.contentType) {
    final type? => MediaType.parse(type),
    null => null,
  };

  /// The body, decoded with the codec of its `Content-Type`.
  ///
  /// If the body is empty, the result is `Pass(null)`. If no codec decodes the body, the result is a `Fail`.
  Checked<Object?> get decoded {
    if (bytes.isEmpty) return const Pass(null);
    final type = response.body.contentType;
    return _codecs
        .forContentType(type)
        .andThen((codec) => codec.decode(bytes, charset: contentType?.parameters['charset']));
  }

  /// The Data of the body, or `null` if the body is empty or does not decode. Use [decoded] to see the issues.
  Object? get data => decoded.valueOrNull;

  /// Parses the Data of the body with the public [contract]. A body that does not decode gives a `Fail`.
  Checked<T> as<T>(Contract<T> contract) => decoded.andThen((data) => contract.parse(data));

  /// The issues of a problem response, in their public form, or `null` if the response is not a problem.
  ///
  /// The issues come from the trace: they are the issues of the node that ended the request. Thus the kinds are
  /// typed, for example `NotFound`. The problem body has the same issues. An internal issue is `cadence.internal`,
  /// as the client sees it. Read the full issues in the [trace].
  Issues? get issues {
    if (status < 400) return null;
    for (final step in trace.steps.reversed) {
      if (step case NodeVisited(:final node, :final issues?) when node == trace.terminalNode) return issues.public;
    }
    return null;
  }

  @override
  String toString() => 'MkResponse($status, ${response.body.contentType ?? 'no content type'}, ${bytes.length} bytes)';
}
