/// The issues that the startup checks of `App.build` find.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// Collects the issues of all startup checks, so `App.build` gives all of them in one `Fail`.
///
/// Each issue tells which route or which setting it is about:
///
/// - The pointer of the issue is `/routes/<endpoint name>` or `/settings/<setting>`.
/// - The `Because` hint starts with the name of the route or the setting.
///
/// The source of each issue is `internal`. A check that is not an error adds a warning. A warning does not stop the
/// build, but the app keeps it, so the start log can show it.
///
/// ```dart
/// final startup = StartupIssues()
///   ..route('GetProduct', const Required(), 'the route needs an authenticator.')
///   ..setting('work', const Required(), 'no unit of work is set.', severity: Severity.warning);
/// return startup.finish(() => app);
/// ```
final class StartupIssues {
  final List<Issue> _issues = [];

  /// Adds an issue about the route with the endpoint name [name].
  void route(String name, IssueKind kind, String reason, {Severity severity = .error}) =>
      _add('routes', name, kind, reason: reason, severity: severity);

  /// Adds an issue about the setting [name] of `App.build`, for example `authenticator`.
  void setting(String name, IssueKind kind, String reason, {Severity severity = .error}) =>
      _add('settings', name, kind, reason: reason, severity: severity);

  /// Adds [issues] that another check made, for example `RouteTable.build`.
  ///
  /// Make sure that each issue tells its route or its setting. This method does not change the issues.
  void addAll(Iterable<Issue> issues) => _issues.addAll(issues);

  /// All issues, in the sequence that the checks added them.
  List<Issue> get issues => .unmodifiable(_issues);

  /// The issues that are not errors.
  List<Issue> get warnings => .unmodifiable(_issues.where((issue) => issue.severity != .error));

  /// Whether one issue or more is an error.
  bool get hasErrors => _issues.any((issue) => issue.severity == .error);

  /// Gives a `Fail` with all issues if there is an error. If not, gives a `Pass` with the value of [build].
  ///
  /// The `Fail` also has the warnings, so a person can see all issues together. This method calls [build] only if
  /// there is no error.
  Checked<T> finish<T>(T Function() build) =>
      hasErrors ? Fail(Issues.of(_issues.first, rest: _issues.skip(1))) : Pass(build());

  /// Adds an issue of the [kind] at the [name] in the [group], with the [reason] and the [severity].
  void _add(String group, String name, IssueKind kind, {required String reason, required Severity severity}) =>
      _issues.add(
        Issue(
          kind,
          at: const IssuePath.from(.internal) / group / name,
          severity: severity,
          hint: Because('$name: $reason'),
        ),
      );
}

/// Runs [check] with a new `StartupIssues`, and gives the issues that the check added.
///
/// A startup check uses this function to give its issues, so that `App.build` can collect them.
List<Issue> collectStartupIssues(void Function(StartupIssues startup) check) {
  final startup = StartupIssues();
  check(startup);
  return startup.issues;
}
