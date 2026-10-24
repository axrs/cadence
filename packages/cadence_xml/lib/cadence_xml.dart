/// The XML codec for cadence.
///
/// Give [XmlCodec] to the `CodecRegistry` of `App.build`. A client that sends `Accept: application/xml` gets the
/// body in the XML shape of RFC 9457 appendix B, and a problem as `application/problem+xml`.
library;

// The library imports itself, so that the references in the comment above can name the exported types.
import 'cadence_xml.dart';

export 'src/xml_codec.dart';
