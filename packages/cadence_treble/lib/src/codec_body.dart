/// A treble request body that a cadence codec encodes.
library;

import 'package:cadence/cadence.dart' as cadence;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:treble/treble.dart' as treble;

import 'converters.dart';

/// Sends the Data [data] through treble, encoded with the cadence [codec].
///
/// For example, a `CborCodec` gives a CBOR body. If the codec cannot encode the Data, [encode] gives an
/// `InvalidRequestFailure` with the issues as its cause. This class does not throw.
final class CodecBody extends treble.RequestBody {
  /// Makes the body of the [data], for the [codec].
  const CodecBody(this.data, this.codec);

  /// The Data to send.
  final Object? data;

  /// The codec that encodes [data].
  final cadence.Codec codec;

  @override
  treble.Result<treble.EncodedBody> encode() => switch (codec.encode(data)) {
    Pass(:final value) => treble.Ok(value.toTreble()),
    Fail(:final issues) => treble.Err(
      treble.InvalidRequestFailure('The ${codec.mediaType.essence} codec cannot encode the body.', cause: issues),
    ),
  };
}
