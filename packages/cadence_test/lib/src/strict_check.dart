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
  final problems = _internalProblems(issues, trace, public);
  final name = trace.endpoint;
  if (name == null || trace.terminalNode == .intercepted || status == 500 || status == 503) return problems;
  final endpoint = routes.firstWhere((route) => route.endpoint.name == name).endpoint;
  if (issues.isEmpty) {
    if (!endpoint.responses.containsKey(status) && !endpoint.documentedIssues.containsKey(status)) {
      problems.add('the status $status is not documented: add $status: ResponseSpec… to $name.responses');
    }
    return problems;
  }
  final codes = _allowedCodes(endpoint, trace, (status: status, limits: rateLimits.of(endpoint)));
  for (final issue in issues) {
    if (issue.kind.visibility == .internal || codes.contains(issue.code)) continue;
    problems.add(_undocumented(issue, (status: status, endpoint: name), public));
  }
  return problems;
}

/// Gives a problem for each internal issue in [issues]. An app must not give an internal issue.
List<String> _internalProblems(List<Issue> issues, DecisionTrace trace, String Function(Issue issue) public) => [
  for (final issue in issues)
    if (issue.kind.visibility == .internal)
      'the app gave the internal issue ${public(issue)}${issue.pointer == null ? '' : ' at ${issue.pointer}'}'
          '${_detail(issue, trace)}. Fix the app; do not document this issue',
];

/// Gives the codes that the [endpoint] can give at the status.
///
/// These are its documented issues, and the issues of the checks that do not depend on the endpoint.
Set<String> _allowedCodes(
  Endpoint<Object?> endpoint,
  DecisionTrace trace,
  ({int status, List<RateLimit> limits}) at,
) => {
  for (final info in endpoint.documentedIssues[at.status] ?? const <IssueInfo>{}) info.code,
  if (at.status == 429 && at.limits.isNotEmpty) RateLimited.info.code,
  if (at.status == 429 && at.limits.any((limit) => limit is WindowLimit && limit.kind == .quota))
    QuotaExceeded.info.code,
  // The check of a write from another site depends on the authenticator of the app, not on the endpoint.
  if (trace.terminalNode == .isCrossSiteWrite) CrossSiteRequest.info.code,
  // The check of the dot segments depends on the path and the settings of the app, not on the endpoint.
  if (trace.terminalNode == .hasDotSegments) Malformed.info.code,
};

/// Gives the problem of an [issue] that the endpoint does not document at the status, with the fix.
String _undocumented(Issue issue, ({int status, String endpoint}) at, String Function(Issue issue) public) {
  final type = '${issue.kind.runtimeType}.info';
  return issue.kind.status == at.status
      ? 'the issue ${public(issue)} (${at.status}) is not documented: add $type to ${at.endpoint}.issues'
      : 'the issue ${public(issue)} is not documented at ${at.status}: add '
            '${at.status}: ResponseSpec.problem(issues: {$type}) to ${at.endpoint}.responses';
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
