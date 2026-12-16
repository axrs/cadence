/// A treble request body that a cadence codec encodes.
library;

import 'package:cadence/cadence.dart' as cadence;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:treble/treble.dart' as treble;
import 'package:treble/wires.dart' show VerboseWire;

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

  /// Gives the media type and the Data, for a log, for example `<application/json> {name: Desk, password: <hidden>}`.
  ///
  /// The value of each field in `VerboseWire.defaultHiddenFields` is `<hidden>`, at each depth of the Data. The names
  /// agree as in `VerboseWire`: in lower case, with only the letters and the digits. Thus `accessToken` agrees with
  /// `access_token`. A `DataFile` shows only its name, its type and its length.
  @override
  String toString() => '<${codec.mediaType.essence}> ${_shown(data)}';

  /// Gives the [value] with `<hidden>` in the place of the value of each hidden field.
  static Object? _shown(Object? value) => switch (value) {
    Map() => {
      for (final MapEntry(:key, value: item) in value.entries) '$key': _hides('$key') ? '<hidden>' : _shown(item),
    },
    List() => [for (final item in value) _shown(item)],
    _ => value,
  };

  /// Whether the log hides the value of the field [name].
  static bool _hides(String name) => _hidden.contains(_normal(name));

  /// The hidden fields of `VerboseWire`, in the form of [_normal].
  static final _hidden = {for (final name in VerboseWire.defaultHiddenFields) _normal(name)};

  /// Gives [name] in lower case, with only its letters and its digits.
  static String _normal(String name) => name.toLowerCase().replaceAll(_separators, '');

  static final _separators = RegExp('[^a-z0-9]');
}
