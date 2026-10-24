/// The CBOR codec for cadence (RFC 8949).
///
/// Give [CborCodec] to the `CodecRegistry` of `App.build`. A client that sends `Accept: application/cbor` gets the
/// body as CBOR, and a problem as `application/problem+cbor`. A stream of items is a CBOR sequence (RFC 8742).
library;

// The library imports itself, so that the references in the comment above can name the exported types.
import 'cadence_cbor.dart';

export 'src/cbor_codec.dart';
