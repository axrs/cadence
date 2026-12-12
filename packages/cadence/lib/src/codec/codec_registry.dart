/// The codecs of an app, and the choice of a codec for a request or a response.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../http/accept_header.dart';
import '../http/media_type.dart';
import 'codec.dart';

/// The result of the negotiation: the [codec] and the [mediaType] of the response.
final class Negotiation {
  /// Makes the result.
  const Negotiation(this.codec, this.mediaType, {required this.matched});

  /// The codec that encodes the response.
  final Codec codec;

  /// The media type of the response. For a problem, it is the `problemType` of the [codec].
  final MediaType mediaType;

  /// Whether `Accept` agrees with the [mediaType]. If it is `false`, the registry used the fallback codec.
  final bool matched;

  @override
  String toString() => 'Negotiation($mediaType${matched ? '' : ', fallback'})';
}

/// The codecs of an app, in the order of preference of the server.
///
/// The registry chooses a codec that can decode for a request, from `Content-Type`. It chooses a codec that can
/// encode for a response, from `Accept`.
final class CodecRegistry {
  /// Makes the registry of the [codecs]. The [fallback] encodes a response when `Accept` agrees with no codec.
  ///
  /// The first codec that can encode is the preferred codec when `Accept` is `*/*`.
  CodecRegistry(List<Codec> codecs, {required this.fallback}) : codecs = List.unmodifiable(codecs);

  /// The codecs, in the order of preference.
  final List<Codec> codecs;

  /// The codec for a response when `Accept` agrees with no codec.
  final Codec fallback;

  /// The media types of the requests that the codecs can decode.
  List<String> get supported => [
    for (final codec in codecs)
      if (codec.canDecode) ...codec.accepts.map((type) => type.essence),
  ];

  /// The media types of the responses that the codecs can encode.
  List<String> get available => [
    for (final codec in codecs)
      if (codec.canEncode) codec.mediaType.essence,
  ];

  /// Returns the first codec that can decode the media type [contentType].
  ///
  /// If [contentType] is `null`, does not parse, or no codec accepts it, returns a `Fail` with
  /// `UnsupportedMediaType` (415).
  Checked<Codec> forContentType(String? contentType) {
    final type = contentType == null ? null : MediaType.tryParse(contentType);
    if (type != null) {
      for (final codec in codecs) {
        if (codec.canDecode && codec.accepts.any((accepted) => _agrees(accepted, type))) return Pass(codec);
      }
    }
    return Fail(Issues.single(UnsupportedMediaType(contentType, supported)));
  }

  /// Chooses the codec and the media type of a response from [accept].
  ///
  /// The steps are:
  ///
  /// 1. Use only the codecs that can encode. For a [problem], a codec agrees with its media type or with its
  ///    `problemType`, and the response has the `problemType`.
  /// 2. Choose the codec with the highest quality. Then choose the most specific range. Then use the order of the
  ///    server.
  /// 3. If no codec agrees, a range with a structured suffix chooses the codec of the suffix. For example,
  ///    `application/vnd.shop.v2+json` chooses the codec of `application/json`, as the decoding does for `*+json`.
  ///    The response has the media type of the codec.
  /// 4. If no codec agrees and [strict] is `true`, return a `Fail` with `NotAcceptable` (406). If [strict] is
  ///    `false`, use the [fallback].
  Checked<Negotiation> negotiate(AcceptHeader accept, {bool problem = false, bool strict = false}) {
    Negotiation? best;
    var bestRank = (0.0, -1);
    for (final codec in codecs) {
      if (!codec.canEncode) continue;
      for (final type in [codec.mediaType, if (problem) codec.problemType]) {
        final rank = accept.qualityOf(type);
        if (rank.$1 > 0 && (rank.$1 > bestRank.$1 || (rank.$1 == bestRank.$1 && rank.$2 > bestRank.$2))) {
          bestRank = rank;
          best = Negotiation(codec, problem ? codec.problemType : codec.mediaType, matched: true);
        }
      }
    }
    if (best != null) return Pass(best);
    if (_bySuffix(accept, problem: problem) case final suffixed?) return Pass(suffixed);
    if (strict) return Fail(Issues.single(NotAcceptable(accept.text, available)));
    return Pass(Negotiation(fallback, problem ? fallback.problemType : fallback.mediaType, matched: false));
  }

  /// Chooses a codec for the range with a structured suffix and the highest quality, or gives `null`.
  ///
  /// A codec agrees with the suffix `json` if its media type is `application/json` or has the suffix `+json`.
  Negotiation? _bySuffix(AcceptHeader accept, {required bool problem}) {
    Negotiation? best;
    var bestQ = 0.0;
    for (final range in accept.ranges) {
      final suffix = range.type.suffix;
      if (suffix == null || range.q <= bestQ) continue;
      for (final codec in codecs) {
        final type = codec.mediaType;
        if (!codec.canEncode || type.type != range.type.type) continue;
        if (type.subtype == suffix || type.suffix == suffix) {
          best = Negotiation(codec, problem ? codec.problemType : type, matched: true);
          bestQ = range.q;
          break;
        }
      }
    }
    return best;
  }

  /// Whether the [accepted] type of a codec agrees with the [received] type. A subtype `*+json` agrees with each
  /// subtype that has the suffix `+json`.
  static bool _agrees(MediaType accepted, MediaType received) {
    if (accepted.type != received.type) return false;
    if (accepted.subtype == received.subtype) return true;
    return accepted.subtype.startsWith('*+') && received.suffix == accepted.subtype.substring(2);
  }
}
