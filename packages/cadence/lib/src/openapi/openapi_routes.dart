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
import '../http/headers.dart';
import '../http/media_type.dart';
import '../reply/payload.dart';
import '../reply/reply.dart';
import '../route/route.dart';
import '../version/version_policy.dart';
import 'contract_snapshot.dart';
import 'open_api_viewer_files.dart';
import 'openapi.dart';

part 'openapi_ui.dart';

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
/// - [versions] is the version policy of the app, the same as for `App.build`. The document of a version then has
///   the prefix of a path source in its servers, and the parameter of a header source. See `openApiVersioning`.
///
/// The document does not have a hidden route. Each route that this function gives is hidden.
///
/// The response has an `ETag` from the SHA-256 hash of the document, so a client can send `If-None-Match` and get
/// `304`. The app makes the document of a version one time, at the first request for it.
///
/// The route `GET <path>` gives an HTML page that shows the document in a browser. The default [ui] is
/// `OpenApiUi.builtIn`. Then the app also serves the script and the stylesheet of the viewer at
/// `GET <path>/viewer.js` and `GET <path>/viewer.css`. The `Content-Security-Policy` adds no host. `OpenApiUi.redoc` and `OpenApiUi.swagger`
/// load a viewer from the URL that you give. `OpenApiUi.none` removes the page.
///
/// The default [authentication] is `Authentication.none`: each caller can read the document. Give an [access] with
/// scopes, an [authenticator] for these routes only, or a [cache] policy to change this. In production,
/// `expectSecureDefaults` fails for a document that each caller can read, unless the test allows it.
List<Route<Object?, D>> openApiRoutes<D>(
  Iterable<Route<Object?, D>> routes, {
  required String title,
  String path = '/openapi',
  List<String> mediaTypes = const ['application/json'],
  List<String> servers = const ['/'],
  Map<String, Object?> securitySchemes = const {
    'bearer': {'type': 'http', 'scheme': 'bearer'},
  },
  Authentication authentication = .none,
  Access access = .none,
  Authenticator<D>? authenticator,
  CachePolicy cache = .none,
  OpenApiUi ui = .builtIn,
  String namespace = Problem.defaultNamespace,
  VersionPolicy versions = const VersionPolicy.single(),
}) {
  final documented = [
    for (final route in routes)
      if (!route.hidden) route,
  ];
  final documentOf = _documentsOf(
    documented,
    title: title,
    mediaTypes: mediaTypes,
    servers: servers,
    securitySchemes: securitySchemes,
    namespace: namespace,
    versions: versions,
  );
  final site = _OpenApiRoutes<D>(path, (authentication: authentication, access: access, cache: cache), authenticator);
  final file = path.split('/').last;
  return [
    site.document(documentOf),
    if (ui.page(title, '$file.json', files: '$file/') case (final html, final policy)) site.viewer(html, policy),
    if (ui.isBuiltIn) ...site.assets(),
  ];
}

/// Gives the function that gives the OpenAPI document of an API version of the [documented] routes. The function
/// makes each document one time.
OpenApiFile Function(ApiVersion version) _documentsOf<D>(
  List<Route<Object?, D>> documented, {
  required String title,
  required List<String> mediaTypes,
  required List<String> servers,
  required Map<String, Object?> securitySchemes,
  required String namespace,
  required VersionPolicy versions,
}) {
  final listing = {for (final route in documented) route.endpoint.name: RouteEntry.of(route.endpoint).toData()};
  final documents = <ApiVersion, OpenApiFile>{};
  return (version) => documents[version] ??= .of(
    openApiDocument(
      contractSnapshotData(documented, version: version, namespace: namespace),
      title: title,
      version: '$version',
      mediaTypes: mediaTypes,
      routes: listing,
      servers: servers,
      securitySchemes: securitySchemes,
      namespace: namespace,
      versioning: openApiVersioning(versions, version),
    ),
  );
}

/// The authentication, the access and the cache policy of the routes of the OpenAPI document.
typedef _Guard = ({Authentication authentication, Access access, CachePolicy cache});

/// The routes of the OpenAPI document at [path]: the document, the viewer and the files of the viewer.
final class _OpenApiRoutes<D> {
  const _OpenApiRoutes(this.path, this.guard, this.authenticator);

  final String path;
  final _Guard guard;
  final Authenticator<D>? authenticator;

  /// The responses of a file with an `ETag`.
  static const _tagged = {
    200: ResponseSpec.empty(headers: {'etag'}),
    304: ResponseSpec.empty(headers: {'etag'}),
  };

  /// Gives the route of the document of the API version of the request, with [documentOf].
  Route<Object?, D> document(OpenApiFile Function(ApiVersion version) documentOf) => _route(
    _get(
      '$path.json',
      const RequestContract(name: 'IncomingOpenApiDocument', read: _readNothing),
      name: openApiDocumentEndpoint,
      responses: _tagged,
      description: 'The OpenAPI 3.1 document of the API version of the request.',
    ),
    _OpenApiHandler(documentOf),
  );

  /// Gives the route of the HTML page of the viewer, with its content security [policy].
  Route<Object?, D> viewer(String html, String policy) => _route(
    _get(
      path,
      const RequestContract(name: 'IncomingOpenApiViewer', read: _readNothing),
      name: openApiViewerEndpoint,
      responses: const {
        200: ResponseSpec.empty(headers: {'content-security-policy'}),
      },
      description: 'An HTML page that shows the OpenAPI document of the API version of the request.',
    ),
    _ViewerHandler(utf8.encode(html), policy),
  );

  /// Gives the routes of the script and the styles of the built-in viewer.
  List<Route<Object?, D>> assets() => [
    _asset('viewer.js', OpenApiUi.scriptEndpoint, (const MediaType('text', 'javascript'), OpenApiViewerFiles.script)),
    _asset('viewer.css', OpenApiUi.stylesEndpoint, (const MediaType('text', 'css'), OpenApiViewerFiles.styles)),
  ];

  /// Gives the route of the file [name] of the viewer, with the media type and the text of the [file].
  Route<Object?, D> _asset(String name, String endpoint, (MediaType, String) file) => _route(
    _get(
      '$path/$name',
      const RequestContract(name: 'IncomingOpenApiViewerFile', read: _readNothing),
      name: endpoint,
      responses: _tagged,
      description: 'A file of the built-in viewer of the OpenAPI document.',
    ),
    _AssetHandler(file.$1, OpenApiFile.text(file.$2)),
  );

  /// Gives the `GET` endpoint [name] at [at], with the guard of the routes.
  Endpoint<Object?> _get(
    String at,
    RequestContract<Object?> incoming, {
    required String name,
    required Map<int, ResponseSpec> responses,
    required String description,
  }) => Endpoint.get(
    at,
    name: name,
    incoming: incoming,
    responses: responses,
    authentication: guard.authentication,
    access: guard.access,
    cache: guard.cache,
    description: description,
  );

  /// Gives the hidden route of the [endpoint] with the [handler].
  Route<Object?, D> _route(Endpoint<Object?> endpoint, ApiHandler<Object?> handler) =>
      .of(endpoint, (_) => handler, authenticator: authenticator, hidden: true);
}

/// The name of the endpoint that gives the OpenAPI document.
const openApiDocumentEndpoint = 'GetOpenApiDocument';

/// The name of the endpoint that gives the HTML page of the OpenAPI document.
const openApiViewerEndpoint = 'GetOpenApiViewer';

Checked<Object?> _readNothing(RequestReader r) => r.build(() => null);

/// Gives the HTML page of the viewer, with the sources that its `Content-Security-Policy` adds.
final class _ViewerHandler extends ActionHandler<Object?> {
  const _ViewerHandler(this.html, this.policy);

  final List<int> html;
  final String policy;

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async => Reply.ok(
    Rendered({
      const MediaType('text', 'html'): () => Pass(EncodedBody.bytes(html, contentType: 'text/html; charset=utf-8')),
    }),
    headers: Headers.of({'content-security-policy': policy}),
  );
}

/// Gives one file of the built-in viewer. The engine compares `If-None-Match` with the entity tag.
final class _AssetHandler extends ResourceHandler<Object?, OpenApiFile> {
  const _AssetHandler(this.type, this.file);

  final MediaType type;
  final OpenApiFile file;

  @override
  Future<Lookup<OpenApiFile>> load(Object? incoming, RequestContext ctx) async => Lookup.found(file);

  @override
  String etag(OpenApiFile resource) => resource.etag;

  @override
  Future<Reply> handleFound(Object? incoming, OpenApiFile resource, RequestContext ctx) async => Reply.ok(
    Rendered({
      type: () => Pass(EncodedBody.bytes(resource.bytes, contentType: '$type; charset=utf-8')),
    }),
  );
}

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
      .json: () => Pass(EncodedBody.bytes(resource.bytes, contentType: 'application/json')),
    }),
  );
}
