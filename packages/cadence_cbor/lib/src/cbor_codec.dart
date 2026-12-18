/// The CBOR codec.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

part 'cbor_writer.dart';
part 'cbor_reader.dart';

/// The codec for `application/cbor` (RFC 8949).
///
/// The [encode] method writes the Data values in this form:
///
/// * A `DataTimestamp` becomes tag 0 with an RFC 3339 text in UTC.
/// * A `DataBytes` becomes a byte string.
/// * A `DataDecimal` becomes tag 4, a decimal fraction.
/// * A `BigInt` becomes an integer if it is in the 64-bit range of CBOR. If it is not, it becomes tag 2 or tag 3.
/// * A `double` becomes a float of 64 bits.
///
/// The [decode] method also reads tag 1 (a time in seconds from the epoch), floats of 16 and 32 bits, and
/// indefinite lengths. It gives the content of an unknown tag. A map key must be a text, and each key must be
/// unique. A map with more than [maxKeysPerObject] keys gives `TooLarge`, and the decoder does not read its keys.
///
/// A problem has the shape of RFC 9457, with the same members as `application/problem+json`. Thus a client
/// can compare a problem in CBOR with a problem in JSON.
final class CborCodec implements SequenceCodec {
  /// Makes the codec. A problem response has the media type [problemType].
  ///
  /// The default is [problemCbor]. Give `application/cbor` if a client must see one media type for each body. The
  /// problem keeps the shape of RFC 9457. This codec does not write the shape of RFC 9290.
  ///
  /// The decoder reads a maximum of [maxNodes] items in one body, and a maximum of [maxKeysPerObject] keys in one
  /// map.
  const CborCodec({
    this.problemType = problemCbor,
    this.maxNodes = defaultMaxNodes,
    this.maxKeysPerObject = defaultMaxKeysPerObject,
  });

  /// The default of [maxNodes].
  static const defaultMaxNodes = Codec.defaultMaxNodes;

  /// The default of [maxKeysPerObject].
  static const defaultMaxKeysPerObject = Codec.defaultMaxKeysPerObject;

  /// The maximum number of items in one body: each array, map, key and scalar counts as one item.
  ///
  /// The decoder makes an object for each item before a rule examines the limits of a list or a map. Thus a small
  /// body of many empty items can use much memory. Above the limit, [decode] gives `TooLarge`. Make the limit larger
  /// if the app reads large bodies of many items.
  final int maxNodes;

  /// The maximum number of keys in one map.
  ///
  /// The hash of a `String` has no seed in the Dart VM. The decoder uses `SeededHash` for the keys of a map, and
  /// this limit keeps each map small. Above it, [decode] gives `TooLarge`. If you make `RequestLimits.keysPerObject`
  /// larger, make this limit larger too.
  final int maxKeysPerObject;

  /// `application/problem+cbor`, the default media type of a problem. IANA does not register it.
  static const problemCbor = MediaType('application', 'problem+cbor');

  /// The maximum depth of arrays and maps that [decode] reads.
  static const maxDepth = Codec.maxDepth;

  static const _cbor = MediaType('application', 'cbor');

  @override
  MediaType get mediaType => _cbor;

  @override
  Set<MediaType> get accepts => _accepts;

  static final _accepts = Set.unmodifiable({_cbor, const MediaType('application', '*+cbor')});

  /// The media type of a problem response. A problem has the shape of RFC 9457.
  @override
  final MediaType problemType;

  @override
  bool get canDecode => true;

  @override
  bool get canEncode => true;

  /// Always `false`. CBOR has numbers and booleans.
  @override
  bool get textOnly => false;

  @override
  Checked<Object?> decode(Uint8List bytes, {String? charset, Map<String, String> parameters = const {}}) {
    final reader = _Reader(bytes, maxNodes, maxKeysPerObject);
    try {
      final value = reader.item(0);
      if (reader.offset != bytes.length) throw _Malformed(reader.offset);
      return Pass(value);
    } on _Malformed catch (error) {
      return Fail(Issues.single(Malformed('cbor', offset: error.offset)));
    } on _TooManyNodes {
      return Fail(Issues.single(TooLarge(Bound(measure: .items, limit: maxNodes))));
    } on _TooManyKeys {
      return Fail(Issues.single(TooLarge(Bound(measure: .items, limit: maxKeysPerObject))));
    } on _Break catch (error) {
      return Fail(Issues.single(Malformed('cbor', offset: error.offset)));
    } on FormatException {
      // A text string with bytes that are not UTF-8.
      return Fail(Issues.single(Malformed('cbor', offset: reader.offset)));
    } on Object {
      // A value out of range, for example a date that `DateTime` cannot hold, is an error of the client.
      return Fail(Issues.single(Malformed('cbor', offset: reader.offset)));
    }
  }

  @override
  Checked<EncodedBody> encode(Object? data) => UnwritableValue.guard(
    () => (_Writer()..value(data)).bytes.takeBytes(),
  ).map((bytes) => EncodedBody.bytes(bytes, contentType: '$mediaType', fixesMediaType: true));

  /// A CBOR sequence (RFC 8742): the items one after the other, with no separator.
  @override
  MediaType get sequenceType => const .new('application', 'cbor-seq');

  @override
  Checked<List<int>> encodeItem(Object? data) => encode(data).map((body) => body.bytes!);

  /// Writes the map `{"$problem": {…}}`, the same as the last line of NDJSON.
  @override
  Checked<List<int>> encodeProblemItem(Object? data) => encodeItem({SequenceCodec.problemKey: data});
}

// The major types of an item (RFC 8949, section 3.1).
const _unsigned = 0;
const _negative = 1;
const _byteString = 2;
const _textString = 3;
const _array = 4;
const _mapType = 5;
const _tagged = 6;
const _simpleOrFloat = 7;

// The head of an item: the major type in the high 3 bits, and the additional information in the low 5 bits (section 3).
const _majorShift = 5;
const _infoMask = 0x1F;
const _oneByte = 24;
const _twoBytes = 25;
const _fourBytes = 26;
const _eightBytes = 27;
const _indefinite = 31;

// The simple values of the major type 7 (section 3.3).
const _falseValue = 20;
const _trueValue = 21;
const _nullValue = 22;
const _undefinedValue = 23;

// The bytes of the major type 7 that the writer writes, and the break code.
const _falseByte = 0xF4;
const _trueByte = 0xF5;
const _nullByte = 0xF6;
const _float64Byte = 0xFB;
const _breakByte = 0xFF;

// The tags that the codec reads and writes (section 3.4).
const _timeText = 0;
const _epochTime = 1;
const _positiveBignum = 2;
const _negativeBignum = 3;
const _decimalFraction = 4;

/// The low 8 bits of an integer.
const _byteMask = 0xFF;

final _maxInt = BigInt.from(0x7FFFFFFFFFFFFFFF);

/// The first time of tag 1, in seconds from the epoch: the start of the year 0000.
///
/// RFC 3339 has the years from 0000 to 9999 only. Thus the rule `Timestamp` refuses another time.
const minEpochSeconds = -62167219200;

/// The time after the last time of tag 1, in seconds from the epoch: the start of the year 10000.
const endEpochSeconds = 253402300800;

/// The largest number of bytes of a bignum (tags 2 and 3). A larger bignum is `Malformed`.
const maxBignumBytes = 64;

/// The largest exponent of a decimal fraction (tag 4), positive or negative. A larger exponent is `Malformed`.
const maxDecimalExponent = 1000;
