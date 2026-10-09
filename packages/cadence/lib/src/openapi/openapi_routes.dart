/// The opt-in routes that serve the OpenAPI document of a running app.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:crypto/crypto.dart';

import '../app/route_listing.dart';
import '../auth/authenticator.dart';
import '../handler/api_handler.dart';
import '../handler/lookup.dart';
import '../handler/request_context.dart';
import '../http/encoded_body.dart';
import '../http/media_type.dart';
import '../reply/payload.dart';
import '../reply/reply.dart';
import '../route/route.dart';
import 'contract_snapshot.dart';
import 'openapi.dart';

/// Gives the routes that serve the OpenAPI 3.1 document of the [routes]. Add them to the routes of the app.
///
/// ```dart
/// final routes = [...shopRoutes, ...openApiRoutes(shopRoutes, title: 'shop')];
/// ```
///
/// The route `GET <path>.json` gives the document of the API version of the request. The version policy of the app
/// chooses the version, as for each other route. The document is the same as the output of `cadence openapi` for
/// that version, if you give the same [title], [mediaTypes], [servers] and [securitySchemes]:
///
/// - [title] is the title of the document. `cadence openapi` uses the name of the package.
/// - [mediaTypes] are the media types of the codecs of the app.
/// - [servers] are the base URLs of the API.
///
/// The document does not have a hidden route. Each route that this function gives is hidden.
///
/// The response has an `ETag` from the SHA-256 hash of the document, so a client can send `If-None-Match` and get
/// `304`. The app makes the document of a version one time, at the first request for it.
///
/// The default [authentication] is `Authentication.none`: each caller can read the document. Give an [access] with
/// scopes, an [authenticator] for these routes only, or a [cache] policy to change this.
List<Route<Object?, D>> openApiRoutes<D>(
  Iterable<Route<Object?, D>> routes, {
  required String title,
  String path = '/openapi',
  List<String> mediaTypes = const ['application/json'],
  List<String> servers = const ['/'],
  Map<String, Object?> securitySchemes = const {
    'bearer': {'type': 'http', 'scheme': 'bearer'},
  },
  Authentication authentication = Authentication.none,
  Access access = Access.none,
  Authenticator<D>? authenticator,
  CachePolicy cache = CachePolicy.none,
}) {
  final documented = [
    for (final route in routes)
      if (!route.hidden) route,
  ];
  final listing = {
    for (final route in documented) route.endpoint.name: RouteEntry.of(route.endpoint).toData(),
  };
  final documents = <ApiVersion, OpenApiFile>{};
  OpenApiFile documentOf(ApiVersion version) => documents[version] ??= OpenApiFile.of(
    openApiDocument(
      contractSnapshotData(documented, version: version),
      title: title,
      version: '$version',
      mediaTypes: mediaTypes,
      routes: listing,
      servers: servers,
      securitySchemes: securitySchemes,
    ),
  );
  return [
    Route<Object?, D>.of(
      Endpoint<Object?>.get(
        '$path.json',
        name: 'GetOpenApiDocument',
        incoming: const RequestContract<Object?>(name: 'IncomingOpenApiDocument', read: _readNothing),
        responses: const {200: ResponseSpec.empty()},
        authentication: authentication,
        access: access,
        cache: cache,
        description: 'The OpenAPI 3.1 document of the API version of the request.',
      ),
      (_) => _OpenApiHandler(documentOf),
      authenticator: authenticator,
      hidden: true,
    ),
  ];
}

/// The encoded OpenAPI document of one version, with its entity tag.
final class OpenApiFile {
  /// Makes the file of the [bytes] with the entity tag [etag].
  const OpenApiFile(this.bytes, this.etag);

  /// Encodes the [document] as JSON, and makes its entity tag from the SHA-256 hash of the bytes.
  factory OpenApiFile.of(Map<String, Object?> document) {
    final bytes = utf8.encode(jsonEncode(document));
    final hash = base64Url.encode(sha256.convert(bytes).bytes.sublist(0, 18));
    return OpenApiFile(bytes, '"$hash"');
  }

  /// The UTF-8 bytes of the JSON document.
  final List<int> bytes;

  /// The strong entity tag, with its quotes.
  final String etag;
}

Checked<Object?> _readNothing(RequestReader r) => r.build(() => null);

/// Gives the document of the version of the request. The engine compares `If-None-Match` with the entity tag.
final class _OpenApiHandler extends ResourceHandler<Object?, OpenApiFile> {
  const _OpenApiHandler(this.documentOf);

  final OpenApiFile Function(ApiVersion version) documentOf;

  @override
  Future<Lookup<OpenApiFile>> load(Object? incoming, RequestContext ctx) async => Lookup.found(documentOf(ctx.version));

  @override
  String? etag(OpenApiFile resource) => resource.etag;

  @override
  Future<Reply> handleFound(Object? incoming, OpenApiFile resource, RequestContext ctx) async => Reply.ok(
    Rendered({
      MediaType.json: () => Pass(EncodedBody.bytes(resource.bytes, contentType: 'application/json')),
    }),
  );
}
