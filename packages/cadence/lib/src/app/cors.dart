/// Cross-origin resource sharing (CORS): which web pages of other origins can call the app.
library;

/// The CORS settings of an app. Give them to `SecurityPolicy.strict(cors:)`. CORS is off by default.
///
/// ```dart
/// SecurityPolicy.strict(cors: Cors.allow(
///   origins: {'https://shop.example', 'https://*.shop.example'},
///   credentials: true,
/// ));
/// ```
///
/// The engine answers a preflight (`OPTIONS` with `Access-Control-Request-Method`) in the SYSTEM phase. It gives
/// each other response to an allowed origin the headers `Access-Control-Allow-Origin` and
/// `Access-Control-Expose-Headers`. A response to an origin that is not allowed gets no CORS header. The browser
/// then refuses the response.
///
/// `App.build` fails in these cases:
///
/// - [origins] has `*` and [credentials] is `true`.
/// - An origin is not a scheme, a host and an optional port, for example `https://shop.example:8443`.
final class Cors {
  /// Allows the [origins] to call the app.
  ///
  /// An origin can start its host with `*.`, for example `https://*.shop.example`. It then agrees with each
  /// subdomain, with the same scheme and port, but not with `https://shop.example`. The origin `*` agrees with each
  /// origin. The origin `null` never agrees.
  const Cors.allow({
    required this.origins,
    this.credentials = false,
    this.allowHeaders = defaultAllowHeaders,
    this.exposeHeaders = defaultExposeHeaders,
    this.maxAge = const Duration(hours: 1),
  });

  /// The request headers that a browser can send by default. The engine also adds the version headers.
  static const defaultAllowHeaders = {
    'accept-language',
    'authorization',
    'content-type',
    'idempotency-key',
    'if-match',
    'if-none-match',
    'if-modified-since',
    'if-unmodified-since',
    'x-request-id',
  };

  /// The response headers that a script can read by default: the headers that cadence sends. The engine also adds
  /// the version header.
  static const defaultExposeHeaders = {
    'content-language',
    'deprecation',
    'etag',
    'idempotent-replayed',
    'last-modified',
    'link',
    'location',
    'ratelimit',
    'ratelimit-policy',
    'retry-after',
    'sunset',
    'x-request-id',
  };

  /// The origins that can call the app, for example `https://shop.example`.
  final Set<String> origins;

  /// Whether a browser sends cookies and credentials to the app. Then the engine never sends the origin `*`.
  final bool credentials;

  /// The request headers that a browser can send, in lower case.
  final Set<String> allowHeaders;

  /// The response headers that a script can read, in lower case.
  final Set<String> exposeHeaders;

  /// How long a browser can keep the answer to a preflight.
  final Duration maxAge;

  /// Whether [origins] has `*`.
  bool get anyOrigin => origins.contains('*');

  /// Whether [origin] is a correct entry of [origins]: a scheme, a host and an optional port. The host can start
  /// with `*.`.
  bool isValidOrigin(String origin) => _Origin.tryParse(origin.replaceFirst('://*.', '://wildcard.')) != null;

  /// Whether the `Origin` header [origin] agrees with one of [origins].
  ///
  /// The value `null` and an origin that does not parse never agree.
  bool allows(String origin) {
    if (origin == 'null') return false;
    final received = _Origin.tryParse(origin);
    if (received == null) return false;
    if (anyOrigin) return true;
    for (final allowed in origins) {
      final wildcard = allowed.contains('://*.');
      final pattern = _Origin.tryParse(allowed.replaceFirst('://*.', '://wildcard.'));
      if (pattern == null || pattern.scheme != received.scheme || pattern.port != received.port) continue;
      if (!wildcard) {
        if (pattern.host == received.host) return true;
        continue;
      }
      // Only a wildcard pattern has the host `wildcard.<suffix>`, so only it has a suffix.
      final suffix = pattern.host.substring('wildcard'.length);
      if (received.host.endsWith(suffix) && received.host.length > suffix.length) return true;
    }
    return false;
  }

  @override
  String toString() => 'Cors.allow(${origins.join(', ')}${credentials ? ', credentials' : ''})';
}

/// The scheme, the host and the port of an origin.
final class _Origin {
  const _Origin(this.scheme, this.host, this.port);

  final String scheme;
  final String host;
  final int port;

  /// Parses an origin such as `https://shop.example:8443`. Gives `null` if the text has a path, a query, a user or
  /// no host.
  ///
  /// Each scheme with a host is an origin, for example `capacitor://localhost` or `chrome-extension://abcdef`. An
  /// app in Capacitor, Tauri or a browser extension sends such an origin.
  static _Origin? tryParse(String text) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null || !uri.hasScheme || uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
    if ((uri.path.isNotEmpty && uri.path != '/') || uri.hasQuery || uri.hasFragment) return null;
    return _Origin(uri.scheme.toLowerCase(), uri.host.toLowerCase(), uri.port);
  }
}
