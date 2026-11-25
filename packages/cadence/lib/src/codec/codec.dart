/// The conversion between bytes and Data for one media type.
library;

import 'dart:typed_data';

import 'package:cadence_contract/cadence_contract.dart';

import '../http/encoded_body.dart';
import '../http/media_type.dart';

/// Changes bytes into Data, and Data into bytes, for one media type.
///
/// A handler does not choose a codec. The engine chooses the codec from `Content-Type` for a request, and from
/// `Accept` for a response. A codec does not throw.
abstract interface class Codec {
  /// The default of the maximum number of values that a codec decodes in one body.
  ///
  /// Each codec of cadence has this default, so that the same limit applies to each format.
  static const defaultMaxNodes = 100000;

  /// The default of the maximum number of keys that a codec decodes in one object or map.
  ///
  /// It is the same as the default of `RequestLimits.keysPerObject`. A codec refuses an object with more keys with
  /// `TooLarge`, before it builds a map. Thus a client cannot make a large hash table of keys with one hash code.
  static const defaultMaxKeysPerObject = 256;

  /// The maximum depth of the lists and maps that a codec decodes. A top-level list or map has the depth 1.
  static const maxDepth = 512;

  /// The media type that [encode] gives, for example `application/json`.
  MediaType get mediaType;

  /// The media types of the requests that this codec can decode. A subtype `*+json` agrees with each subtype that
  /// has the suffix `+json`.
  Set<MediaType> get accepts;

  /// The media type of a problem response, for example `application/problem+json`.
  MediaType get problemType;

  /// Whether this codec can decode a request body.
  ///
  /// If it is `false`, the registry does not use this codec for a request, and [decode] returns a `Fail`.
  bool get canDecode;

  /// Whether this codec can encode a response body.
  ///
  /// If it is `false`, the registry does not use this codec for a response, and [encode] returns a `Fail`.
  bool get canEncode;

  /// Whether [decode] gives only texts, for example a form. Then the engine parses the body with
  /// `Coercion.fromText`, so a text such as `"12"` can become a number.
  bool get textOnly;

  /// Changes [bytes] into Data. The [charset] is the parameter of `Content-Type`, or `null`. The [parameters] are
  /// all the parameters of `Content-Type`, with lower-case names, for example the `boundary` of a multipart body.
  ///
  /// If the bytes are not correct, returns a `Fail` with `Malformed` (400).
  Checked<Object?> decode(Uint8List bytes, {String? charset, Map<String, String> parameters = const {}});

  /// Changes [data] into bytes with the media type [mediaType].
  ///
  /// If this codec cannot write the [data], returns a `Fail` with an internal issue (500).
  Checked<EncodedBody> encode(Object? data);
}

/// A codec that can also write a stream of items, for example NDJSON for JSON or a CBOR sequence for CBOR.
///
/// The engine uses it for a `StreamedPayload`. It writes each item alone, with no state between the items.
abstract interface class SequenceCodec implements Codec {
  /// The key of the map that holds the problem in the last item of a stream: `{"$problem": {…}}`.
  ///
  /// A client reads this key, so each format uses the same key.
  static const problemKey = r'$problem';

  /// The media type of the stream, for example `application/x-ndjson`.
  MediaType get sequenceType;

  /// Changes the Data of one item into its bytes in the stream, with its separator.
  ///
  /// If this codec cannot write the [data], returns a `Fail` with an internal issue (500).
  Checked<List<int>> encodeItem(Object? data);

  /// Changes the Data of the problem that ends a stream into its bytes in the stream.
  ///
  /// If this codec cannot write the [data], returns a `Fail` with an internal issue (500).
  Checked<List<int>> encodeProblemItem(Object? data);
}

/// A codec that writes a problem in a different form from a body, for example XML with the root `<problem>`.
///
/// The engine calls [encodeProblem] for a problem response if the codec of the response implements this interface.
/// Else it calls `encode`.
abstract interface class ProblemCodec implements Codec {
  /// Changes the Data of a problem into bytes with the media type `problemType`.
  ///
  /// If this codec cannot write the [data], returns a `Fail` with an internal issue (500).
  Checked<EncodedBody> encodeProblem(Object? data);
}
