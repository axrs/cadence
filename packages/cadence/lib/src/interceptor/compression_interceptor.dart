/// The interceptor that compresses the body of a response for `Accept-Encoding`.
library;

import '../http/encoded_body.dart';
import '../http/raw_response.dart';
import '../trace/node.dart';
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
/// - The response has no `Content-Encoding`.
/// - [compressible] accepts the content type. The default accepts text, JSON, XML and CBOR.
///
/// Each response gets `Vary: Accept-Encoding`. A compressed response with a strong `ETag` gets a weak `ETag`,
/// because the bytes are not the same as the bytes of the uncompressed response.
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
    exchange.trace.visit(Node.hasAcceptEncoding, header == null ? Answer.no : Answer.yes);
    final response = await next(exchange);
    final headers = response.headers.add('vary', 'Accept-Encoding');
    final body = response.body;
    final compressor = header == null ? null : choose(header);
    if (compressor == null ||
        body.bytes == null ||
        body.bytes!.length < minimumBytes ||
        body.contentEncoding != null ||
        response.headers.contains('content-encoding') ||
        !compressible(body.contentType)) {
      return RawResponse(status: response.status, headers: headers, body: body);
    }
    exchange.trace.note('compression', compressor.name);
    final etag = headers.first('etag');
    return RawResponse(
      status: response.status,
      headers: etag != null && !etag.startsWith('W/') ? headers.set('etag', 'W/$etag') : headers,
      body: EncodedBody.bytes(
        compressor.encode(body.bytes!),
        contentType: body.contentType,
        contentEncoding: compressor.name,
        fixesMediaType: body.fixesMediaType,
      ),
    );
  }

  /// The compressor that the value of `Accept-Encoding` prefers, or `null` if it accepts none of them.
  ///
  /// A coding that the header does not name gets the quality of `*`, or 0 if there is no `*`.
  Compressor? choose(String header) {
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
