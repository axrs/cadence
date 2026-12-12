/// The interceptor that compresses the body of a response for `Accept-Encoding`.
library;

import '../http/encoded_body.dart';
import '../http/entity_tag.dart';
import '../http/headers.dart';
import '../http/raw_request.dart';
import '../http/raw_response.dart';
import 'interceptor.dart';

/// One content coding, for example `gzip`, and the function that compresses the bytes.
///
/// The core of cadence does not use `dart:io`, so the app gives the function. On a server, `dart:io` has one:
///
/// ```dart
/// Compressor('gzip', gzip.encode)
/// ```
final class Compressor {
  /// Makes the content coding [name] with the function [encode].
  const Compressor(this.name, this.encode);

  /// The name of the content coding, in lower case, for example `gzip` or `br`.
  final String name;

  /// Compresses the bytes. Do not throw from this function.
  final List<int> Function(List<int> bytes) encode;

  @override
  String toString() => 'Compressor($name)';
}

/// Compresses the body of each response with the content coding that `Accept-Encoding` prefers.
///
/// The interceptor chooses the coding from [compressors] with the highest quality in `Accept-Encoding`. If two
/// codings have the same quality, it uses the order of [compressors]. It compresses a response only in these
/// cases:
///
/// - The body is a list of bytes with [minimumBytes] or more. The interceptor does not compress a stream.
/// - The status is not `206`, and the response has no `Content-Encoding` and no `Content-Range`. The ranges of a
///   `206` are ranges of the bytes that are not compressed.
/// - [compressible] accepts the content type. The default accepts text, JSON, XML and CBOR.
///
/// A compressed response has no `Accept-Ranges`, because the engine gives a range of the bytes that are not
/// compressed. Each response gets `Vary: Accept-Encoding`. The bytes of a compressed response are another representation, so a
/// strong `ETag` gets the coding, for example `"v1-gzip"` (RFC 9110, section 8.8.3.3). The engine accepts that tag in
/// `If-Match` and `If-None-Match`, so a client of a compressed body can still send a precondition. A coding that is
/// not in `EntityTag.contentCodings` gives a weak `ETag` in place of the coded tag.
///
/// The interceptor records the node `has_accept_encoding` in the trace, and the note `compression` with the
/// coding that it used.
final class CompressionInterceptor<R> implements Interceptor<R> {
  /// Makes the interceptor with the [compressors], in the order of the server.
  const CompressionInterceptor(this.compressors, {this.minimumBytes = 1024, this.compressible = textual});

  /// The content codings that the interceptor can use, in the order of the server.
  final List<Compressor> compressors;

  /// The smallest body that the interceptor compresses. The default is 1024 bytes.
  final int minimumBytes;

  /// Whether the interceptor compresses a body with the content type. The value is `null` for a body with no
  /// content type.
  final bool Function(String? contentType) compressible;

  /// Accepts text, JSON, XML and CBOR, for example `text/html`, `application/problem+json` and `application/cbor`.
  static bool textual(String? contentType) {
    if (contentType == null) return false;
    final type = contentType.split(';').first.trim().toLowerCase();
    return type.startsWith('text/') ||
        type.endsWith('/json') ||
        type.endsWith('+json') ||
        type.endsWith('/xml') ||
        type.endsWith('+xml') ||
        type.endsWith('/cbor') ||
        type.endsWith('+cbor');
  }

  @override
  Future<RawResponse> intercept(Exchange<R> exchange, Next<R> next) async {
    final header = exchange.request.header('accept-encoding');
    exchange.trace.visit(.hasAcceptEncoding, header == null ? .no : .yes);
    final response = await next(exchange);
    final headers = response.headers.add('vary', 'Accept-Encoding');
    final body = response.body;
    final compressor = header == null ? null : choose(header);
    if (response.status == 304 && compressor != null) {
      return RawResponse(status: 304, headers: _notModifiedTag(exchange.request, headers, compressor), body: body);
    }
    if (compressor == null || !_compresses(response)) {
      return RawResponse(status: response.status, headers: headers, body: body);
    }
    exchange.trace.note('compression', compressor.name);
    return _compressed(response, headers, compressor);
  }

  /// Whether the interceptor compresses the body of the [response].
  ///
  /// The body must have bytes, at least [minimumBytes], no coding and a type that it can compress. A partial
  /// response is not compressed.
  bool _compresses(RawResponse response) {
    final body = response.body;
    final bytes = body.bytes;
    return bytes != null &&
        bytes.length >= minimumBytes &&
        body.contentEncoding == null &&
        !response.headers.contains('content-encoding') &&
        response.status != 206 &&
        !response.headers.contains('content-range') &&
        compressible(body.contentType);
  }

  /// Gives the [response] with its body compressed by the [compressor], and the [headers] of the coding.
  static RawResponse _compressed(RawResponse response, Headers headers, Compressor compressor) {
    final body = response.body;
    final plain = headers.reset('accept-ranges');
    return RawResponse(
      status: response.status,
      headers: switch (plain.first('etag')) {
        null => plain,
        final etag => plain.set('etag', _codedTag(etag, compressor.name)),
      },
      body: EncodedBody.bytes(
        compressor.encode(body.bytes ?? const []),
        contentType: body.contentType,
        contentEncoding: compressor.name,
        fixesMediaType: body.fixesMediaType,
      ),
    );
  }

  /// Gives the [headers] of a `304` with the `ETag` that the `200` sent.
  ///
  /// A `304` has no body, so the interceptor does not know if the `200` was compressed. If `If-None-Match` has the
  /// tag with the coding of the [compressor], the cache keeps that tag. Thus the `304` sends it too (RFC 9110
  /// §15.4.5). Else the headers do not change.
  static Headers _notModifiedTag(RawRequest request, Headers headers, Compressor compressor) {
    final etag = headers.first('etag');
    final match = request.header('if-none-match');
    if (etag == null || match == null) return headers;
    final coded = _codedTag(etag, compressor.name);
    return coded != etag && match.contains(coded) ? headers.set('etag', coded) : headers;
  }

  /// Gives the `ETag` of the body with the content [coding]: the strong tag with the coding, or a weak tag.
  ///
  /// A weak tag, or a value that does not parse, does not change.
  static String _codedTag(String etag, String coding) => switch (EntityTag.tryParse(etag)) {
    final tag? when !tag.weak => '${tag.withCoding(coding.toLowerCase()) ?? EntityTag(tag.opaque, weak: true)}',
    _ => etag,
  };

  /// Gives the quality of each coding that the value of `Accept-Encoding` names. A coding with no `q` has 1.
  static Map<String, double> _qualitiesOf(String header) {
    final qualities = <String, double>{};
    for (final part in header.split(',')) {
      final pieces = part.split(';');
      final name = pieces.first.trim().toLowerCase();
      if (name.isEmpty) continue;
      var q = 1.0;
      for (final parameter in pieces.skip(1)) {
        final [key, ...value] = parameter.split('=');
        if (key.trim().toLowerCase() == 'q') q = (double.tryParse(value.join('=').trim()) ?? 1).clamp(0, 1).toDouble();
      }
      qualities[name] = q;
    }
    return qualities;
  }

  /// The compressor that the value of `Accept-Encoding` prefers, or `null` if it accepts none of them.
  ///
  /// A coding that the header does not name gets the quality of `*`, or 0 if there is no `*`.
  Compressor? choose(String header) {
    final qualities = _qualitiesOf(header);
    Compressor? best;
    var bestQ = 0.0;
    for (final compressor in compressors) {
      final q = qualities[compressor.name.toLowerCase()] ?? qualities['*'] ?? 0;
      if (q > bestQ) {
        best = compressor;
        bestQ = q;
      }
    }
    return best;
  }

  @override
  String toString() => 'CompressionInterceptor(${compressors.map((c) => c.name).join(', ')})';
}
