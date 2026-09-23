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
  const SecurityPolicy.strict({this.problems = ProblemExposure.public, this.environment = Environment.fromRuntime})
    : relaxed = false;

  /// The settings for local development only. A problem shows the causes of an internal issue.
  ///
  /// `App.build` writes a warning on each start. If the environment is [Environment.production], `App.build`
  /// fails. Core cadence counts [Environment.fromRuntime] as production, so give [Environment.local] if the
  /// adapter does not tell the environment.
  const SecurityPolicy.relaxed({this.environment = Environment.fromRuntime})
    : problems = ProblemExposure.internal,
      relaxed = true;

  const SecurityPolicy._(this.problems, this.environment, this.relaxed);

  /// How much detail a problem shows about an internal issue.
  final ProblemExposure problems;

  /// Where the app runs.
  final Environment environment;

  /// Whether the settings come from [SecurityPolicy.relaxed].
  final bool relaxed;

  /// Returns a copy of these settings with each value that is not `null`.
  SecurityPolicy copyWith({ProblemExposure? problems, Environment? environment}) =>
      SecurityPolicy._(problems ?? this.problems, environment ?? this.environment, relaxed);

  @override
  String toString() =>
      'SecurityPolicy.${relaxed ? 'relaxed' : 'strict'}(problems: ${problems.name}, environment: ${environment.name})';
}
