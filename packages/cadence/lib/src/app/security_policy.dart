/// The security settings of an app, with a strict default and a relaxed preset for local development.
library;

/// Where the app runs.
enum Environment {
  /// A server that real callers use. The strict rules apply.
  production,

  /// The computer of a developer.
  local,

  /// The environment that the runtime tells. Core cadence does not know the runtime, so it counts as [production]
  /// until an adapter tells [local].
  fromRuntime
  ;

  /// Returns this environment, or the environment of the [runtime] for [fromRuntime].
  ///
  /// If the runtime does not tell, the result is [production], because it is the safe value.
  Environment resolve({Environment? runtime}) => switch (this) {
    fromRuntime => switch (runtime) {
      null || fromRuntime => production,
      final known => known,
    },
    final known => known,
  };
}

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

/// How much detail a problem shows about an internal issue.
enum ProblemExposure {
  /// A problem shows `cadence.internal` and the request id only. The causes stay in the trace and the logs.
  public,

  /// A problem also shows the causes of an internal issue. Use it only for local development. `App.build` fails if
  /// the environment is [Environment.production].
  internal,
}

/// The security settings of an app.
///
/// The default is [SecurityPolicy.strict], so an app with no security settings is safe. Each setting that is less
/// safe has its own name, and the startup listing shows it. `App.build` fails if a setting is not safe for the
/// [environment].
///
/// ```dart
/// App.build(security: const SecurityPolicy.strict());   // The same as no `security`.
/// App.build(security: const SecurityPolicy.relaxed(environment: Environment.local));
/// ```
final class SecurityPolicy {
  /// The safe settings. This is the default of `App.build`.
  const SecurityPolicy.strict({
    this.headers = const SecureHeaders.api(),
    this.problems = ProblemExposure.public,
    this.environment = Environment.fromRuntime,
  }) : relaxed = false;

  /// The settings for local development only. A problem shows the causes of an internal issue, and no response
  /// gets `Strict-Transport-Security`.
  ///
  /// `App.build` writes a warning on each start. If the environment is [Environment.production], `App.build`
  /// fails. Core cadence counts [Environment.fromRuntime] as production, so give [Environment.local] if the
  /// adapter does not tell the environment.
  const SecurityPolicy.relaxed({this.environment = Environment.fromRuntime})
    : headers = const SecureHeaders.api(hsts: false),
      problems = ProblemExposure.internal,
      relaxed = true;

  const SecurityPolicy._(this.headers, this.problems, this.environment, this.relaxed);

  /// The security headers of each response.
  final SecureHeaders headers;

  /// How much detail a problem shows about an internal issue.
  final ProblemExposure problems;

  /// Where the app runs.
  final Environment environment;

  /// Whether the settings come from [SecurityPolicy.relaxed].
  final bool relaxed;

  /// Returns a copy of these settings with each value that is not `null`.
  SecurityPolicy copyWith({SecureHeaders? headers, ProblemExposure? problems, Environment? environment}) =>
      SecurityPolicy._(headers ?? this.headers, problems ?? this.problems, environment ?? this.environment, relaxed);

  @override
  String toString() =>
      'SecurityPolicy.${relaxed ? 'relaxed' : 'strict'}(problems: ${problems.name}, environment: ${environment.name})';
}
