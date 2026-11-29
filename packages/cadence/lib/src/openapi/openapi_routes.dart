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

/// The viewer of the HTML page of the OpenAPI document.
///
/// [OpenApiUi.builtIn] is the default. The app serves all its files, so the page works with no connection to the internet.
///
/// [OpenApiUi.redoc] and [OpenApiUi.swagger] load the files of the viewer from the URLs that the app gives, for
/// example from a CDN. Use a URL with a fixed version of the viewer. Then the page does not change when the viewer
/// changes.
///
/// ```dart
/// OpenApiUi.redoc('https://cdn.redoc.ly/redoc/v2.5.0/bundles/redoc.standalone.js')
/// OpenApiUi.swagger(
///   'https://unpkg.com/swagger-ui-dist@5.17.14/swagger-ui-bundle.js',
///   'https://unpkg.com/swagger-ui-dist@5.17.14/swagger-ui.css',
/// )
/// ```
final class OpenApiUi {
  const OpenApiUi._(this.name, this.script, this.stylesheet);

  /// A page with Redoc, from the [script] of its standalone bundle.
  const OpenApiUi.redoc(String this.script) : name = 'redoc', stylesheet = null;

  /// A page with Swagger UI, from the [script] of its bundle and its [stylesheet].
  const OpenApiUi.swagger(String this.script, String this.stylesheet) : name = 'swagger';

  /// No page.
  static const none = OpenApiUi._('none', null, null);

  /// The viewer of cadence. This is the default.
  ///
  /// The page shows the operations by tag, with their parameters, schemas, responses and issues. It sends no request
  /// to an operation of the API.
  static const builtIn = OpenApiUi._('builtIn', null, null);

  /// The name of the endpoint that gives the script of the [builtIn] viewer.
  static const scriptEndpoint = 'GetOpenApiViewerScript';

  /// The name of the endpoint that gives the stylesheet of the [builtIn] viewer.
  static const stylesEndpoint = 'GetOpenApiViewerStyles';

  /// The name of the viewer: `none`, `builtIn`, `redoc` or `swagger`.
  final String name;

  /// The URL of the script of the viewer, or `null` for [none] and [builtIn].
  final String? script;

  /// The URL of the stylesheet of the viewer, or `null`.
  final String? stylesheet;

  /// Gives `true` for [builtIn].
  bool get isBuiltIn => name == 'builtIn';

  /// Gives the HTML of the page with the [title], and the sources that its `Content-Security-Policy` adds.
  ///
  /// The page reads the document at the relative URL [document]. The page of [builtIn] reads its files from the
  /// relative folder [files]. Gives `null` for [none].
  (String, String)? page(String title, String document, {String files = ''}) {
    final head = [
      '<!DOCTYPE html>',
      '<html lang="en">',
      '<head>',
      '<meta charset="utf-8">',
      '<meta name="viewport" content="width=device-width, initial-scale=1">',
      '<title>${const HtmlEscape(.element).convert(title)}</title>',
    ];
    if (isBuiltIn) return (_builtInPage(head, document, files: files), '');
    final script = this.script;
    if (script == null) return null;
    return switch (stylesheet) {
      final stylesheet? => _swaggerPage(head, document, (script: script, stylesheet: stylesheet)),
      null => _redocPage(head, document, script),
    };
  }

  /// Gives the HTML of the built-in page. The page reads its files from the relative folder [files].
  static String _builtInPage(List<String> head, String document, {required String files}) => _lines([
    ...head,
    '<link rel="stylesheet" href="${_attribute.convert('${files}viewer.css')}">',
    '</head>',
    '<body data-document="${_attribute.convert(document)}">',
    '<div id="viewer"><p>The page loads the document.</p></div>',
    '<script src="${_attribute.convert('${files}viewer.js')}"></script>',
    '</body>',
    '</html>',
  ]);

  /// Gives the HTML of a Swagger UI page, and the sources of its policy. The policy allows the hash of the inline
  /// script.
  static (String, String) _swaggerPage(
    List<String> head,
    String document,
    ({String script, String stylesheet}) urls,
  ) {
    final init = "SwaggerUIBundle({url: ${jsonEncode(document)}, dom_id: '#swagger-ui'});";
    final hash = base64.encode(sha256.convert(utf8.encode(init)).bytes);
    return (
      _lines([
        ...head,
        '<link rel="stylesheet" href="${_attribute.convert(urls.stylesheet)}">',
        '</head>',
        '<body>',
        '<div id="swagger-ui"></div>',
        '<script src="${_attribute.convert(urls.script)}"></script>',
        '<script>$init</script>',
        '</body>',
        '</html>',
      ]),
      "script-src ${_origin(urls.script)} 'sha256-$hash'; style-src ${_origin(urls.stylesheet)} 'unsafe-inline'; "
          'img-src data:',
    );
  }

  /// Gives the HTML of a Redoc page, and the sources of its policy.
  static (String, String) _redocPage(List<String> head, String document, String script) {
    final origin = _origin(script);
    return (
      _lines([
        ...head,
        '</head>',
        '<body>',
        '<redoc spec-url="${_attribute.convert(document)}"></redoc>',
        '<script src="${_attribute.convert(script)}"></script>',
        '</body>',
        '</html>',
      ]),
      "script-src $origin; style-src 'unsafe-inline'; worker-src blob:; img-src data: $origin",
    );
  }

  /// The escape of the value of an HTML attribute.
  static const _attribute = HtmlEscape(.attribute);

  /// Gives the [lines] as one text, with a line feed after each line.
  static String _lines(List<String> lines) => '${lines.join('\n')}\n';

  static String _origin(String url) {
    final uri = Uri.tryParse(url);
    return uri != null && uri.hasScheme && uri.host.isNotEmpty ? uri.origin : "'self'";
  }

  @override
  String toString() => 'OpenApiUi.$name';
}

/// The encoded OpenAPI document of one version, with its entity tag.
final class OpenApiFile {
  /// Makes the file of the [bytes] with the entity tag [etag].
  const OpenApiFile(this.bytes, this.etag);

  /// Encodes the [document] as JSON, and makes its entity tag from the SHA-256 hash of the bytes.
  factory OpenApiFile.of(Map<String, Object?> document) => OpenApiFile.text(jsonEncode(document));

  /// Encodes the [text] as UTF-8, and makes its entity tag from the SHA-256 hash of the bytes.
  factory OpenApiFile.text(String text) {
    final bytes = utf8.encode(text);
    final hash = base64Url.encode(sha256.convert(bytes).bytes.sublist(0, 18));
    return OpenApiFile(bytes, '"$hash"');
  }

  /// The UTF-8 bytes of the JSON document.
  final List<int> bytes;

  /// The strong entity tag, with its quotes.
  final String etag;
}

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
