part of 'app.dart';

/// Gives an issue if [namespace] is not correct, or if it makes two codes the same.
///
/// A code of the framework in the namespace, for example `shop.not_found`, must not be the code of a domain kind
/// that a route declares.
List<Issue> _checkNamespace<D>(String namespace, List<Route<Object?, D>> routes) => collectStartupIssues((startup) {
  if (!Problem.namespacePattern.hasMatch(namespace)) {
    startup.setting(
      'namespace',
      const Inconsistent(['namespace'], 'invalidNamespace'),
      'the namespace "$namespace" is not correct. Use a lowercase letter, then lowercase letters, digits or _.',
    );
    return;
  }
  for (final MapEntry(key: public, value: sources) in _publicCodes(namespace, routes).entries) {
    if (sources.length < 2) continue;
    startup.setting(
      'namespace',
      Inconsistent(['namespace', public], 'namespaceClash'),
      'in the namespace "$namespace", the codes ${(sources.toList()..sort()).join(' and ')} are both $public. '
          'Give the domain kind a different code, or use a different namespace.',
    );
  }
});

/// Gives the codes of the issues that the [routes] document, for each public code in the [namespace].
Map<String, Set<String>> _publicCodes<D>(String namespace, List<Route<Object?, D>> routes) {
  final infos = routes.expand((route) => route.endpoint.documentedIssues.values.expand((infos) => infos));
  final codes = <String, Set<String>>{};
  for (final info in infos) {
    (codes[Problem.publicCode(info.code, namespace: namespace)] ??= {}).add(info.code);
  }
  return codes;
}

/// Gives the issues of the idempotency declaration of [endpoint].
List<Issue> _checkDeclaration(
  Endpoint<Object?> endpoint,
  IdempotencyPolicy policy,
  SecurityPolicy security, {
  required bool hasStore,
  required bool hasWork,
}) => collectStartupIssues((startup) {
  void add(IssueKind kind, String reason) => startup.route(endpoint.name, kind, reason);
  final declaration = endpoint.idempotency;
  if (policy.requireDeclaration &&
      declaration.mode == .none &&
      (endpoint.method == HttpMethod.post || endpoint.method == HttpMethod.patch)) {
    add(
      const Required(),
      'a ${endpoint.method.value} endpoint must declare its idempotency. Give Idempotency.required, '
      'Idempotency.optional, or Idempotency.notApplicable with a reason.',
    );
  }
  if (!declaration.usesKeys) return;
  _checkKeySource(endpoint, add);
  _checkKeyNeeds(add, hasStore: hasStore, hasWork: hasWork);
  _checkKeyScope(endpoint, (policy: policy, security: security), add);
});

/// A function that adds a startup issue of the [kind], with the [reason].
typedef _AddIssue = void Function(IssueKind kind, String reason);

/// Adds an issue if the key comes from a body that the [endpoint] does not take, or if the endpoint is a `QUERY`.
void _checkKeySource(Endpoint<Object?> endpoint, _AddIssue add) {
  final declaration = endpoint.idempotency;
  if (declaration.key is BodyKeySource && endpoint.incoming.body == .none) {
    add(
      const Inconsistent(['incoming.body', 'idempotency.key'], 'body_key_needs_body'),
      'the idempotency key comes from the body (${declaration.key}), but the endpoint takes no body.',
    );
  }
  if (endpoint.method == HttpMethod.query) {
    add(
      const Inconsistent(['method', 'idempotency'], 'query_takes_no_keys'),
      'a QUERY endpoint is idempotent, so it takes no idempotency keys. Give Idempotency.none.',
    );
  }
}

/// Adds an issue if the app has no unit of work or no store for the idempotency keys.
void _checkKeyNeeds(_AddIssue add, {required bool hasStore, required bool hasWork}) {
  if (!hasWork) {
    add(
      const Inconsistent(['work', 'idempotency'], 'idempotency_needs_work'),
      'the endpoint uses idempotency keys, which need a unit of work, but the app has none. Give App.build a work.',
    );
  }
  if (!hasStore) {
    add(
      const Required(),
      'the endpoint uses idempotency keys, but the app has no store. Give App.build an idempotency function.',
    );
  }
}

/// Adds an issue if an anonymous caller has no scope for the key. Also adds an issue if the lease of the
/// [settings] is not longer than the timeout of the [endpoint].
void _checkKeyScope(
  Endpoint<Object?> endpoint,
  ({IdempotencyPolicy policy, SecurityPolicy security}) settings,
  _AddIssue add,
) {
  final (:policy, :security) = settings;
  final declaration = endpoint.idempotency;
  if (declaration.scope.usesCaller && endpoint.authentication != .required) {
    add(
      const Inconsistent(['authentication', 'idempotency.scope'], 'anonymous_idempotency_needs_scope'),
      'an anonymous caller has no subject, so a key would be shared by all callers. Give the declaration a '
      'scope, for example IdempotencyScope.by(clientIdOf, name: "client_id").',
    );
  }
  final timeout = security.limits.timeoutsOf(endpoint).request!;
  if (policy.lease <= timeout) {
    add(
      const Inconsistent(['idempotency.policy.lease', 'timeout'], 'lease_not_longer_than_timeout'),
      'the lease of a claim (${policy.lease}) must be longer than the timeout of the endpoint ($timeout). If '
      'not, a retry can claim the key while the first request still runs.',
    );
  }
}

/// Gives the issues of the incoming contract of [endpoint]: the path parameters and the text patterns.
List<Issue> _checkIncoming(Endpoint<Object?> endpoint) => [
  ..._checkPathParameters(endpoint),
  ...checkTextPatterns(endpoint),
];

/// Compares the parameters of the path template of [endpoint] with the path values that its incoming contract reads.
///
/// - A path value that the contract reads and the template does not have is an error. Each request then gets `422`.
/// - A parameter of the template that the contract does not read is a warning, if the contract reads other path
///   values. A contract that reads no path value gives no warning: the handler ignores the path on purpose.
///
/// A template that does not parse has its issue from `RouteTable.build`, so this function does nothing for it.
List<Issue> _checkPathParameters(Endpoint<Object?> endpoint) => collectStartupIssues((startup) {
  if (PathTemplate.parse(endpoint.path) case Pass(value: final template)) {
    final read = endpoint.incoming.describe().children['path']?.children.keys.toList() ?? const <String>[];
    final names = template.parameters.isEmpty ? 'no parameters' : 'the parameters ${template.parameters.join(', ')}';
    for (final name in read.where((name) => !template.parameters.contains(name))) {
      startup.route(
        endpoint.name,
        Inconsistent(['path', name], 'path_parameter_not_in_template'),
        'the contract ${endpoint.incoming.name} reads the path value $name, but the template ${endpoint.path} has '
        '$names. Each request gets 422. Use the same name in the template and in the contract.',
      );
    }
    if (read.isNotEmpty) _checkUnread(startup, endpoint, template.parameters.where((name) => !read.contains(name)));
  }
});

/// Adds a warning for each parameter of the template of the [endpoint] that its contract does not read.
void _checkUnread(StartupIssues startup, Endpoint<Object?> endpoint, Iterable<String> unread) {
  for (final name in unread) {
    startup.route(
      endpoint.name,
      Inconsistent(['path', name], 'path_parameter_not_read'),
      'the template ${endpoint.path} has the parameter $name, but the contract ${endpoint.incoming.name} does not '
      'read it.',
      severity: .warning,
    );
  }
}
