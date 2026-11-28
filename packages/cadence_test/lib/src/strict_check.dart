/// The checks of the strict mode of `MkApp`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// Gives the problems that strict mode finds in [handled], or an empty list. [routes] are the routes of the app,
/// and [rateLimits] are its rate limits.
///
/// The checks are:
///
/// - An issue of an internal kind is a fault: for example the safety net, an outgoing `ContractViolation` or an
///   `UnregisteredEffect`.
/// - The status and each issue must be in the documents of the endpoint. The statuses `500` and `503` are always
///   in the documents. The `429` issues of the limits of the app are in the documents of each endpoint that they
///   apply to. The `400` of the `has_dot_segments` node is in the documents of each endpoint.
///
/// A request with no endpoint (the SYSTEM phase) and a response of an interceptor get only the first check. Each
/// code in a message is the code that a client sees, in the [namespace].
List<String> strictProblems(
  List<Route<Object?, Object?>> routes,
  Handled handled, {
  RateLimits rateLimits = const RateLimits(),
  String namespace = Problem.defaultNamespace,
}) {
  String public(Issue issue) => Problem.publicCode(issue.code, namespace: namespace);
  final trace = handled.trace;
  final status = handled.response.status;
  final issues = terminalIssues(trace);
  final problems = <String>[
    for (final issue in issues)
      if (issue.kind.visibility == .internal)
        'the app gave the internal issue ${public(issue)}${issue.pointer == null ? '' : ' at ${issue.pointer}'}'
            '${_detail(issue, trace)}. Fix the app; do not document this issue',
  ];
  final name = trace.endpoint;
  if (name == null || trace.terminalNode == .intercepted || status == 500 || status == 503) return problems;
  final endpoint = routes.firstWhere((route) => route.endpoint.name == name).endpoint;
  final documented = endpoint.documentedIssues;
  if (issues.isEmpty) {
    if (!endpoint.responses.containsKey(status) && !documented.containsKey(status)) {
      problems.add('the status $status is not documented: add $status: ResponseSpec… to $name.responses');
    }
    return problems;
  }
  final limits = rateLimits.of(endpoint);
  final codes = {
    for (final info in documented[status] ?? const <IssueInfo>{}) info.code,
    if (status == 429 && limits.isNotEmpty) RateLimited.info.code,
    if (status == 429 && limits.any((limit) => limit.kind == .quota)) QuotaExceeded.info.code,
    // The check of a write from another site depends on the authenticator of the app, not on the endpoint.
    if (trace.terminalNode == .isCrossSiteWrite) CrossSiteRequest.info.code,
    // The check of the dot segments depends on the path and the settings of the app, not on the endpoint.
    if (trace.terminalNode == .hasDotSegments) Malformed.info.code,
  };
  for (final issue in issues) {
    if (issue.kind.visibility == .internal || codes.contains(issue.code)) continue;
    final type = '${issue.kind.runtimeType}.info';
    problems.add(
      issue.kind.status == status
          ? 'the issue ${public(issue)} ($status) is not documented: add $type to $name.issues'
          : 'the issue ${public(issue)} is not documented at $status: add '
                '$status: ResponseSpec.problem(issues: {$type}) to $name.responses',
    );
  }
  return problems;
}

/// The issues of the node that decided the status of [trace].
List<Issue> terminalIssues(DecisionTrace trace) {
  for (final step in trace.steps.reversed) {
    if (step case NodeVisited(:final node, :final issues) when node == trace.terminalNode) {
      return [...?issues];
    }
  }
  return const [];
}

/// The detail of an internal issue:
///
/// - for an issue of the safety net, the type of the exception
/// - for a `ContractViolation`, the causes
/// - for an `UnregisteredEffect`, the type of the effect and the fix.
String _detail(Issue issue, DecisionTrace trace) {
  if (issue.kind is Unexpected) {
    for (final step in trace.steps) {
      if (step case SafetyNet(:final errorType)) return ' (the safety net caught a $errorType)';
    }
  }
  if (issue.kind case ContractViolation(:final contract)) {
    final causes = [...?issue.causes];
    return ' (the response does not agree with $contract: ${causes.map((cause) => '$cause').join(', ')})';
  }
  if (issue.kind case UnregisteredEffect(:final type)) {
    return ' ($type has no route: add an `EffectRoute` for $type to `EffectHandling(registry:)`)';
  }
  return '';
}
