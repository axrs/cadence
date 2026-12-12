/// The client that calls the endpoints of a cadence API through treble.
library;

import 'package:cadence/cadence.dart' as cadence;
import 'package:treble/treble.dart' as treble;

import 'client_retry.dart';
import 'endpoint_response.dart';
import 'issue_catalog.dart';

/// Holds what each typed call to an `Endpoint` needs: the treble [api], the [codecs] and the pinned [apiVersion].
///
/// ```dart
/// final client = CadenceClient(api: treble.Api(base: Uri.parse('https://shop.example'), wire: wire));
/// final result = await getProduct.call(client, const IncomingGetProduct(productId: 'prd_1', include: {}));
/// ```
final class CadenceClient {
  /// Makes the client.
  ///
  /// The first of the [codecs] that can encode encodes each request body. The codecs decode the bodies of the
  /// responses by their `content-type`. If [apiVersion] is not `null`, each request has the `api-version` header.
  /// The client calls [onDeprecation] for each response with a `deprecation` or a `sunset` header.
  ///
  /// The [issues] catalog gives the kind of each issue in a problem. The default is [IssueCatalog.standard]. The
  /// [retry] policy sends a request again; see [ClientRetry]. After a 401, the client calls [onUnauthorized] one
  /// time for each call. If it gives `true`, for example after a refresh of the token, the client sends the
  /// request again.
  CadenceClient({
    required this.api,
    List<cadence.Codec> codecs = const [cadence.JsonCodec()],
    IssueCatalog? issues,
    this.retry = const ClientRetry.standard(),
    this.apiVersion,
    this.onDeprecation,
    this.onUnauthorized,
  }) : codecs = List.unmodifiable(codecs),
       issues = issues ?? IssueCatalog.standard();

  /// The catalog that gives the kind of each issue in a problem.
  final IssueCatalog issues;

  /// When the client sends a request again.
  final ClientRetry retry;

  /// Refreshes the authentication after a 401. If it gives `true`, the client sends the request again.
  final Future<bool> Function()? onUnauthorized;

  /// The treble API: the base address, the wire and the decorators.
  final treble.Api api;

  /// The codecs, in the order of preference.
  final List<cadence.Codec> codecs;

  /// The version of the API that the client sends in the `api-version` header, or `null`.
  final String? apiVersion;

  /// Gets the name of the endpoint and the meta data of each response from a deprecated endpoint.
  final void Function(String endpoint, ResponseMeta meta)? onDeprecation;

  /// The value of the `accept` header: the media types and the problem types of the codecs that can decode.
  String get accept => {
    for (final codec in codecs)
      if (codec.canDecode) ...[codec.mediaType.essence, codec.problemType.essence],
  }.join(', ');

  /// The codec that encodes a request body, or `null` if no codec can encode.
  cadence.Codec? get bodyCodec {
    for (final codec in codecs) {
      if (codec.canEncode) return codec;
    }
    return null;
  }

  /// The codec that decodes a body with the [contentType], or `null` if no codec agrees with it.
  ///
  /// A codec agrees with its accepted media types and with its problem type.
  cadence.Codec? codecFor(String? contentType) {
    final type = contentType == null ? null : cadence.MediaType.tryParse(contentType);
    if (type == null) return null;
    for (final codec in codecs) {
      if (!codec.canDecode) continue;
      if (codec.problemType.essence == type.essence) return codec;
      for (final accepted in codec.accepts) {
        if (accepted.essence == type.essence) return codec;
        if (accepted.subtype.startsWith('*+') &&
            accepted.type == type.type &&
            type.subtype.endsWith(accepted.subtype.substring(1))) {
          return codec;
        }
      }
    }
    return null;
  }

  @override
  String toString() => 'CadenceClient(${api.base})';
}
