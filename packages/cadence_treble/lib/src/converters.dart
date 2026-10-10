/// The converters between the HTTP types of cadence and the HTTP types of treble.
library;

import 'package:cadence/cadence.dart' as cadence;
import 'package:cadence_contract/cadence_contract.dart' as contract;
import 'package:treble/treble.dart' as treble;

/// Converts cadence `Headers` to treble `Headers`.
extension HeadersToTreble on cadence.Headers {
  /// Gives treble `Headers` with the same names and values, in the same sequence.
  treble.Headers toTreble() =>
      entries.fold(const treble.Headers.empty(), (headers, entry) => headers.add(entry.key, entry.value));
}

/// Converts treble `Headers` to cadence `Headers`.
extension HeadersToCadence on treble.Headers {
  /// Gives cadence `Headers` with the same names and values, in the same sequence.
  cadence.Headers toCadence() =>
      entries.fold(const cadence.Headers.empty(), (headers, entry) => headers.add(entry.key, entry.value));
}

/// Converts a cadence `HttpMethod` to a treble `HttpMethod`.
extension HttpMethodToTreble on contract.HttpMethod {
  /// Gives the treble method with the same name.
  ///
  /// treble has no constants for `TRACE`, `CONNECT` and `QUERY`. The result has the same name for these methods too.
  treble.HttpMethod toTreble() => treble.HttpMethod(value);
}

/// Converts a treble `HttpMethod` to a cadence `HttpMethod`.
extension HttpMethodToCadence on treble.HttpMethod {
  /// Gives the cadence method with the same name.
  contract.HttpMethod toCadence() => contract.HttpMethod(value);
}

/// Converts a cadence `StatusClass` to a treble `StatusClass`.
extension StatusClassToTreble on cadence.StatusClass {
  /// Gives the treble value with the same name.
  treble.StatusClass toTreble() => treble.StatusClass.values.byName(name);
}

/// Converts a treble `StatusClass` to a cadence `StatusClass`.
extension StatusClassToCadence on treble.StatusClass {
  /// Gives the cadence value with the same name.
  cadence.StatusClass toCadence() => cadence.StatusClass.values.byName(name);
}

/// Converts a cadence `EncodedBody` to a treble `EncodedBody`.
extension EncodedBodyToTreble on cadence.EncodedBody {
  /// Gives a treble `EncodedBody` with the same bytes or stream, and the same headers and length.
  ///
  /// The result uses the same list or stream. It does not copy the bytes. Thus you can read a stream only one time,
  /// from this body or from the result.
  treble.EncodedBody toTreble() => switch (bytes) {
    final bytes? => treble.EncodedBody.bytes(
      bytes,
      contentType: contentType,
      contentEncoding: contentEncoding,
      fixesMediaType: fixesMediaType,
    ),
    null => treble.EncodedBody.stream(
      stream!,
      contentType: contentType,
      contentEncoding: contentEncoding,
      fixesMediaType: fixesMediaType,
      length: length,
    ),
  };
}

/// Converts a treble `EncodedBody` to a cadence `EncodedBody`.
extension EncodedBodyToCadence on treble.EncodedBody {
  /// Gives a cadence `EncodedBody` with the same bytes or stream, and the same headers and length.
  ///
  /// The result uses the same list or stream. It does not copy the bytes. Thus you can read a stream only one time,
  /// from this body or from the result.
  cadence.EncodedBody toCadence() => switch (bytes) {
    final bytes? => cadence.EncodedBody.bytes(
      bytes,
      contentType: contentType,
      contentEncoding: contentEncoding,
      fixesMediaType: fixesMediaType,
    ),
    null => cadence.EncodedBody.stream(
      stream!,
      contentType: contentType,
      contentEncoding: contentEncoding,
      fixesMediaType: fixesMediaType,
      length: length,
    ),
  };
}
