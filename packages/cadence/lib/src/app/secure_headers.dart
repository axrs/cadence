part of 'security_policy.dart';

/// The security headers of each response.
///
/// The engine adds them to each response, also a problem. It removes `Server` and `X-Powered-By`, so a caller cannot
/// easily find the software of the server.
final class SecureHeaders {
  /// The headers for an API that gives data, not pages.
  ///
  /// If [hsts] is `true`, a response to an HTTPS request gets `Strict-Transport-Security`. The engine does not send
  /// it to `localhost`, or to a request with no `https` in its URI.
  const SecureHeaders.api({this.hsts = true, this.hstsMaxAge = const Duration(days: 365)});

  /// Whether a response to an HTTPS request gets `Strict-Transport-Security`.
  final bool hsts;

  /// The time that a browser uses only HTTPS for the host.
  final Duration hstsMaxAge;

  /// The headers that each response gets.
  static const values = {
    'X-Content-Type-Options': 'nosniff',
    'Content-Security-Policy': "default-src 'none'; frame-ancestors 'none'; base-uri 'none'",
    'Referrer-Policy': 'no-referrer',
    'Cross-Origin-Resource-Policy': 'same-origin',
    'Cross-Origin-Opener-Policy': 'same-origin',
  };

  /// The headers that the engine removes from each response.
  static const removed = {'Server', 'X-Powered-By'};

  /// The `Content-Security-Policy` of an HTML page. The page can load its own resources, and nothing else.
  static const htmlPolicy = "default-src 'self'; object-src 'none'; frame-ancestors 'none'; base-uri 'none'";

  /// The directives of [htmlPolicy] that a route cannot change.
  static const fixedDirectives = {'frame-ancestors', 'base-uri', 'object-src'};

  /// Gives the `Content-Security-Policy` of an HTML page: [htmlPolicy], extended with the [route] policy.
  ///
  /// The [route] policy can add sources to a directive. It cannot remove a source, and it cannot change the
  /// [fixedDirectives]. A new fetch directive, for example `script-src`, also keeps the sources of `default-src`.
  /// If [route] is `null` or empty, gives [htmlPolicy].
  static String htmlPolicyWith(String? route) {
    if (route == null || route.isEmpty) return htmlPolicy;
    final directives = {..._htmlDirectives};
    for (final MapEntry(key: name, value: sources) in _directives(route).entries) {
      if (fixedDirectives.contains(name)) continue;
      final kept = directives[name] ?? (name.endsWith('-src') ? directives['default-src']! : const <String>[]);
      final known = kept.toSet();
      directives[name] = [
        ...kept.where((source) => source != "'none'"),
        for (final source in sources)
          if (!known.contains(source) && source != "'none'") source,
      ];
    }
    return [
      for (final MapEntry(key: name, value: sources) in directives.entries) [name, ...sources].join(' '),
    ].join('; ');
  }

  /// The directives of [htmlPolicy]. The engine parses the policy one time.
  static final _htmlDirectives = _directives(htmlPolicy);

  /// The white space between the sources of a directive.
  static final _spaces = RegExp(r'\s+');

  static Map<String, List<String>> _directives(String policy) => {
    for (final part in policy.split(';'))
      if (part.trim().split(_spaces) case [final name, ...final sources] when name.isNotEmpty)
        name.toLowerCase(): sources,
  };

  /// The value of `Strict-Transport-Security`.
  String get hstsValue => 'max-age=${hstsMaxAge.inSeconds}; includeSubDomains';

  /// Whether a response to a request for [uri] gets `Strict-Transport-Security`.
  ///
  /// The scheme of [uri] must be `https`, and the host must not be `localhost` or a loopback address.
  bool hstsFor(Uri uri) =>
      hsts && uri.scheme == 'https' && !const {'localhost', '127.0.0.1', '::1', '[::1]'}.contains(uri.host);

  @override
  String toString() => 'SecureHeaders.api(hsts: $hsts)';
}
