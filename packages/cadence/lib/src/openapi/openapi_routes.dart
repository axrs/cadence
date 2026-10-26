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
/// If [ui] is not `OpenApiUi.none`, the route `GET <path>` also gives an HTML page that shows the document. The page
/// loads the script of the viewer from the URL in [ui], so cadence has no JavaScript. Its `Content-Security-Policy`
/// adds only the sources that the viewer needs.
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
  Authentication authentication = Authentication.none,
  Access access = Access.none,
  Authenticator<D>? authenticator,
  CachePolicy cache = CachePolicy.none,
  OpenApiUi ui = OpenApiUi.none,
  String namespace = Problem.defaultNamespace,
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
      contractSnapshotData(documented, version: version, namespace: namespace),
      title: title,
      version: '$version',
      mediaTypes: mediaTypes,
      routes: listing,
      servers: servers,
      securitySchemes: securitySchemes,
      namespace: namespace,
    ),
  );
  return [
    Route<Object?, D>.of(
      Endpoint<Object?>.get(
        '$path.json',
        name: openApiDocumentEndpoint,
        incoming: const RequestContract<Object?>(name: 'IncomingOpenApiDocument', read: _readNothing),
        responses: const {
          200: ResponseSpec.empty(headers: {'etag'}),
          304: ResponseSpec.empty(headers: {'etag'}),
        },
        authentication: authentication,
        access: access,
        cache: cache,
        description: 'The OpenAPI 3.1 document of the API version of the request.',
      ),
      (_) => _OpenApiHandler(documentOf),
      authenticator: authenticator,
      hidden: true,
    ),
    if (ui.page(title, '${path.split('/').last}.json') case (final html, final policy))
      Route<Object?, D>.of(
        Endpoint<Object?>.get(
          path,
          name: openApiViewerEndpoint,
          incoming: const RequestContract<Object?>(name: 'IncomingOpenApiViewer', read: _readNothing),
          responses: const {
            200: ResponseSpec.empty(headers: {'content-security-policy'}),
          },
          authentication: authentication,
          access: access,
          cache: cache,
          description: 'An HTML page that shows the OpenAPI document of the API version of the request.',
        ),
        (_) => _ViewerHandler(utf8.encode(html), policy),
        authenticator: authenticator,
        hidden: true,
      ),
  ];
}

/// The name of the endpoint that gives the OpenAPI document.
const openApiDocumentEndpoint = 'GetOpenApiDocument';

/// The name of the endpoint that gives the HTML page of the OpenAPI document.
const openApiViewerEndpoint = 'GetOpenApiViewer';

/// The viewer of the HTML page of the OpenAPI document.
///
/// The page loads the files of the viewer from the URLs that the app gives, for example from a CDN. Use a URL with a
/// fixed version of the viewer, so that the page does not change when the viewer changes.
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

  /// No page. This is the default.
  static const none = OpenApiUi._('none', null, null);

  /// The name of the viewer: `none`, `redoc` or `swagger`.
  final String name;

  /// The URL of the script of the viewer, or `null` for [none].
  final String? script;

  /// The URL of the stylesheet of the viewer, or `null`.
  final String? stylesheet;

  /// Gives the HTML of the page with the [title], and the sources that its `Content-Security-Policy` adds. The page
  /// reads the document at the relative URL [document]. Gives `null` for [none].
  (String, String)? page(String title, String document) {
    final script = this.script;
    if (script == null) return null;
    const escape = HtmlEscape(HtmlEscapeMode.attribute);
    String lines(List<String> lines) => '${lines.join('\n')}\n';
    final head = [
      '<!DOCTYPE html>',
      '<html lang="en">',
      '<head>',
      '<meta charset="utf-8">',
      '<meta name="viewport" content="width=device-width, initial-scale=1">',
      '<title>${const HtmlEscape(HtmlEscapeMode.element).convert(title)}</title>',
    ];
    final origin = _origin(script);
    if (stylesheet case final stylesheet?) {
      final init = "SwaggerUIBundle({url: ${jsonEncode(document)}, dom_id: '#swagger-ui'});";
      final hash = base64.encode(sha256.convert(utf8.encode(init)).bytes);
      return (
        lines([
          ...head,
          '<link rel="stylesheet" href="${escape.convert(stylesheet)}">',
          '</head>',
          '<body>',
          '<div id="swagger-ui"></div>',
          '<script src="${escape.convert(script)}"></script>',
          '<script>$init</script>',
          '</body>',
          '</html>',
        ]),
        "script-src $origin 'sha256-$hash'; style-src ${_origin(stylesheet)} 'unsafe-inline'; img-src data:",
      );
    }
    return (
      lines([
        ...head,
        '</head>',
        '<body>',
        '<redoc spec-url="${escape.convert(document)}"></redoc>',
        '<script src="${escape.convert(script)}"></script>',
        '</body>',
        '</html>',
      ]),
      "script-src $origin; style-src 'unsafe-inline'; worker-src blob:; img-src data: $origin",
    );
  }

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
