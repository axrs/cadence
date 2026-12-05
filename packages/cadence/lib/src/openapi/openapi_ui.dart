part of 'openapi_routes.dart';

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
