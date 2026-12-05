/// One check of the security defaults of each route of an app.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/expect.dart' show fail;

import 'fake_idempotency_store.dart';
import 'fake_outbox_store.dart';
import 'fake_unit_of_work.dart';
import 'mk_app.dart';
import 'mk_request.dart';
import 'strict_check.dart' show terminalIssues;

/// A rule that [expectSecureDefaults] checks.
enum SecureRule {
  /// Each response has the headers of `SecureHeaders`, and has no `Server` and no `X-Powered-By`.
  headers,

  /// A response to an authenticated caller has `Cache-Control: no-store`, unless the endpoint has a private
  /// cache policy.
  noStore,

  /// A `500` shows only the code `cadence.internal` and the request id.
  internalErrors,

  /// An origin that is not allowed gets no `Access-Control-Allow-Origin`, and a preflight lists the methods of
  /// the route. The origin `*` allows each origin, so it fails this rule.
  cors,

  /// A URI, headers, a body and a depth that are too large give `414`, `431`, `413` and `400`.
  limits,

  /// In production, the OpenAPI document and its page of `openApiRoutes` are not open to each caller. If the
  /// document is public on purpose, allow the rule for `GetOpenApiDocument` and `GetOpenApiViewer`.
  publicDocs,

  /// A write from another site gets `403` with `CrossSiteRequest`, on each endpoint whose authenticator reads a
  /// cookie (`ReadsCookies`).
  crossSite,

  /// A path with a dot segment, for example `...` or `..%5C`, gets `400` with `cadence.malformed` at the node
  /// `has_dot_segments`.
  dotSegments,
}

/// The dot segments that [expectSecureDefaults] puts in a path. Dart removes `.` and `..` when it parses a URI, so
/// the engine never sees them. These segments reach the engine.
const _dotSegments = ['...', '..%5Cx'];

/// The origin that [expectSecureDefaults] sends as an origin that is not allowed.
const _refusedOrigin = 'https://not-allowed.invalid';

/// Checks the security defaults of each route of the [app], and fails with all failures.
///
/// For each route, the check sends a request with the method and the path of the endpoint. Each parameter of the
/// path is `x`. The check sends the requests to `App.handle`, so the strict mode of `MkApp` does not apply. It
/// checks each [SecureRule]:
///
/// - [SecureRule.headers]: for each route.
/// - [SecureRule.noStore]: for each route, if you give [authenticate]. The function adds the credentials of a
///   caller to a request, for example `(request) => request.bearer(token)`. A route that answers `401` is not
///   checked. A route with `Authentication.none` is not checked, because the engine does not authenticate its
///   caller.
/// - [SecureRule.internalErrors]: for each route. The check makes a copy of the app with an interceptor that
///   throws.
/// - [SecureRule.cors]: for each route, if the app has CORS.
/// - [SecureRule.limits]: the URI and the headers on the first route. The body and the depth on each route that
///   can have a body. A route that requires authentication needs [authenticate] for the body checks.
/// - [SecureRule.publicDocs]: for each route of `openApiRoutes`, if the environment of the app is production.
/// - [SecureRule.crossSite]: for each route with a method that is not safe, an authentication and an authenticator
///   that reads a cookie. An endpoint in `CrossSiteWrites.exempt` is not checked.
/// - [SecureRule.dotSegments]: for each route with no `Route.allowDotSegments`. The check puts `...` and `..%5Cx`
///   in the first parameter of the path. If the path has no parameter, the check adds them as a last segment. If
///   `RequestLimits.allowDotSegments` is `true`, each route fails this rule.
///
/// An HTML page passes [SecureRule.headers] with the policy of `SecureHeaders.htmlPolicyWith`: the fixed
/// directives of the HTML policy must stay.
///
/// If a team allows a failure on purpose, give the names of its routes for the rule in [allow]. The name `*`
/// allows the rule on each route. The failure message names the rule and the route of each failure.
///
/// ```dart
/// test('secure defaults hold on every route', () => expectSecureDefaults(app, authenticate: (r) => r.bearer('t')));
/// ```
Future<void> expectSecureDefaults<D>(
  MkApp<D> app, {
  MkRequest Function(MkRequest request)? authenticate,
  Map<SecureRule, Set<String>> allow = const {},
}) async {
  final run = _SecureRun<D>(app.app, authenticate: authenticate, allow: allow);
  for (final route in app.app.routes) {
    await run.checkRoute(route);
  }
  await run.checkRequestLimits();
  run.report();
}

/// One run of [expectSecureDefaults]. It sends the requests of each rule, and keeps the failures.
final class _SecureRun<D> {
  _SecureRun(this.core, {required this.authenticate, required this.allow}) {
    final copy = _throwingCopy(core);
    if (copy case Fail(:final issues)) {
      _failures.add('internalErrors: the copy of the app with an interceptor that throws did not build: $issues');
    }
    _throwing.addAll([?copy.valueOrNull]);
  }

  /// The app under test.
  final App<D, D> core;

  /// The limits of the requests of the app under test.
  RequestLimits get _limits => core.security.limits;

  /// Adds the credentials of a caller to a request, or `null` if the test gives no credentials.
  final MkRequest Function(MkRequest request)? authenticate;

  /// The routes of each rule that can fail on purpose.
  final Map<SecureRule, Set<String>> allow;

  final _failures = <String>[];
  final _requestIds = <String>[];

  /// The copy of the app with an interceptor that throws, if the copy built.
  final _throwing = <App<D, D>>[];

  /// Adds a failure of the [rule] at the [route], if the check did not pass and the rule is not allowed.
  void _expect(SecureRule rule, String route, {required bool passed, required String message}) {
    final allowed = allow[rule] ?? const <String>{};
    if (passed || allowed.contains(route) || allowed.contains('*')) return;
    _failures.add('${rule.name} at $route: $message');
  }

  /// Gives the [request] to the app, or to the app [to], and gives the result.
  Future<Handled> _handle(MkRequest request, {App<D, D>? to}) {
    final target = to ?? core;
    final id = 'req_secure_${_requestIds.length + 1}';
    _requestIds.add(id);
    return target.handle(request.toRaw(codecs: target.codecs, versions: target.versions, requestId: id).valueOrNull!);
  }

  /// Gives the [request] to the app, or to the app [to], and gives the response.
  Future<RawResponse> _send(MkRequest request, {App<D, D>? to}) async => (await _handle(request, to: to)).response;

  /// Gives the [request] with the credentials of a caller, if the test gives them.
  MkRequest _caller(MkRequest request) => authenticate?.call(request) ?? request;

  /// Checks each rule on the [route].
  Future<void> checkRoute(Route<Object?, D> route) async {
    final base = _requestFor(route.endpoint, core.versions);
    final plain = await _send(base);
    _expect(
      .headers,
      route.endpoint.name,
      passed: _hasSecureHeaders(plain),
      message: 'the response has not got the security headers',
    );
    _checkPublicDocs(route);
    await _checkNoStore(route.endpoint, base);
    await _checkCrossSite(route, base);
    await _checkDotSegments(route);
    await _checkInternalErrors(route.endpoint, base);
    await _checkCors(route.endpoint, base);
    await _checkBodyLimits(route.endpoint, base);
  }

  /// In production, checks that the OpenAPI document and its viewer need an authentication.
  void _checkPublicDocs(Route<Object?, D> route) {
    final name = route.endpoint.name;
    if (!route.hidden || (name != openApiDocumentEndpoint && name != openApiViewerEndpoint)) return;
    if (core.security.environment.resolve() != .production) return;
    _expect(
      .publicDocs,
      name,
      passed: route.endpoint.authentication != .none,
      message: 'each caller can read the OpenAPI document in production. Give the route an authentication',
    );
  }

  /// Checks the `Cache-Control` of a response to a caller with credentials.
  Future<void> _checkNoStore(Endpoint<Object?> endpoint, MkRequest base) async {
    final authenticate = this.authenticate;
    if (authenticate == null || endpoint.authentication == .none) return;
    final response = await _send(authenticate(base));
    if (response.status == 401) return;
    final success = response.isSuccess || response.status == 304;
    final expected = success && endpoint.cache.scope == .private ? endpoint.cache.headerValue : 'no-store';
    final actual = response.headers.first('cache-control');
    _expect(
      .noStore,
      endpoint.name,
      passed: actual == expected,
      message: 'Cache-Control is ${actual ?? 'absent'}, not ${expected ?? 'absent'}',
    );
  }

  /// Checks that the app refuses a write from another site, if the route reads cookies.
  Future<void> _checkCrossSite(Route<Object?, D> route, MkRequest base) async {
    final endpoint = route.endpoint;
    if (!_readsCookies(route.authenticator ?? core.authenticator) ||
        const {'GET', 'HEAD', 'OPTIONS', 'TRACE'}.contains(endpoint.method.value) ||
        endpoint.authentication == .none ||
        core.security.crossSite.exempt.contains(endpoint.name)) {
      return;
    }
    final response = await _send(_caller(base).header('sec-fetch-site', 'cross-site').header('origin', _refusedOrigin));
    _expect(
      .crossSite,
      endpoint.name,
      passed: response.status == 403,
      message: 'a write from $_refusedOrigin with Sec-Fetch-Site: cross-site gave ${response.status}, not 403',
    );
  }

  /// Checks that the app refuses each path with dot segments, if the route does not allow them.
  Future<void> _checkDotSegments(Route<Object?, D> route) async {
    if (route.allowDotSegments) return;
    for (final segment in _dotSegments) {
      final request = _requestFor(route.endpoint, core.versions, dots: segment);
      final handled = await _handle(request);
      final status = handled.response.status;
      final node = handled.trace.terminalNode;
      final codes = [for (final issue in terminalIssues(handled.trace)) issue.code];
      _expect(
        .dotSegments,
        route.endpoint.name,
        passed: status == 400 && node == .hasDotSegments && codes.contains(Malformed.info.code),
        message:
            'the path ${request.uri.path} gave $status at ${node.wireName}, not 400 at has_dot_segments'
            '${_limits.allowDotSegments ? '. RequestLimits.allowDotSegments is true' : ''}',
      );
    }
  }

  /// Checks that a `500` shows only `cadence.internal`.
  Future<void> _checkInternalErrors(Endpoint<Object?> endpoint, MkRequest base) async {
    for (final throwing in _throwing) {
      final response = await _send(base, to: throwing);
      _expect(
        .internalErrors,
        endpoint.name,
        passed: _onlyInternal(response),
        message: 'the 500 shows more than cadence.internal',
      );
    }
  }

  /// Checks that the CORS headers go only to an allowed origin, if the app has a CORS policy.
  Future<void> _checkCors(Endpoint<Object?> endpoint, MkRequest base) async {
    final cors = core.security.cors;
    if (cors == null) return;
    final preflight = MkRequest(
      .options,
      base.uri.toString(),
    ).header('access-control-request-method', endpoint.method.value);
    final refused = await _send(preflight.header('origin', _refusedOrigin));
    final simple = await _send(base.header('origin', _refusedOrigin));
    _expect(
      .cors,
      endpoint.name,
      passed:
          refused.headers.first('access-control-allow-origin') == null &&
          simple.headers.first('access-control-allow-origin') == null,
      message: 'the origin $_refusedOrigin is not allowed, but it got Access-Control-Allow-Origin',
    );
    if (_allowedOrigin(cors) case final origin?) await _checkAllowedOrigin(endpoint, preflight, origin);
  }

  /// Checks that the preflight from an allowed [origin] lists the method of the [endpoint].
  Future<void> _checkAllowedOrigin(Endpoint<Object?> endpoint, MkRequest preflight, String origin) async {
    final allowed = await _send(preflight.header('origin', origin));
    final methods = allowed.headers.first('access-control-allow-methods') ?? '';
    _expect(
      .cors,
      endpoint.name,
      passed: methods.split(',').map((method) => method.trim()).contains(endpoint.method.value),
      message: 'the preflight from $origin does not list ${endpoint.method.value}: "$methods"',
    );
  }

  /// Checks the limits of the size and of the depth of a body, if the route takes a body.
  Future<void> _checkBodyLimits(Endpoint<Object?> endpoint, MkRequest base) async {
    if (endpoint.incoming.body == .none || (endpoint.authentication == .required && authenticate == null)) return;
    final limit = endpoint.maxBodyBytes ?? _limits.bodyBytes;
    final large = await _send(_caller(base.raw(List.filled(limit + 1, 0x20)).contentType('application/json')));
    _expect(
      .limits,
      endpoint.name,
      passed: large.status == 413,
      message: 'a body of ${limit + 1} bytes gave ${large.status}',
    );
    final depth = _limits.depth;
    if (depth >= limit ~/ 2) return;
    // Put a value in the last list. An empty list has no value at the depth of the limit.
    final nested = utf8.encode('${'[' * (depth + 1)}0${']' * (depth + 1)}');
    final deep = await _send(_caller(base.raw(nested).contentType('application/json')));
    _expect(
      .limits,
      endpoint.name,
      passed: deep.status == 400,
      message: 'a body ${depth + 1} levels deep gave ${deep.status}',
    );
  }

  /// Checks the limits of the URI and of the headers on the first route.
  Future<void> checkRequestLimits() async {
    if (core.routes.isEmpty) return;
    final first = core.routes.first.endpoint;
    final base = _requestFor(first, core.versions);
    final longUri = await _send(base.query('q', 'a' * _limits.uriLength));
    _expect(
      .limits,
      first.name,
      passed: longUri.status == 414,
      message: 'a URI that is too long gave ${longUri.status}',
    );
    final largeHeaders = await _send(base.header('x-large', 'a' * _limits.headerBytes));
    _expect(
      .limits,
      first.name,
      passed: largeHeaders.status == 431,
      message: 'headers that are too large gave ${largeHeaders.status}',
    );
  }

  /// Fails the test if a check failed.
  void report() {
    if (_failures.isEmpty) return;
    fail(
      'expectSecureDefaults: ${_failures.length} failure(s):\n'
      '${_failures.map((failure) => '  - $failure').join('\n')}\n'
      'If a failure is on purpose, give its route for the rule in allow.',
    );
  }
}

/// Gives a copy of the [core] app with an interceptor that throws, and with fake stores.
Checked<App<D, D>> _throwingCopy<D>(App<D, D> core) => App.build<D, D>(
  routes: core.routes,
  root: core.root,
  work: core.work ?? FakeUnitOfWork<D>(),
  authenticator: core.authenticator,
  idempotency: IdempotencyKeys(store: (_) => FakeIdempotencyStore(), policy: core.idempotencyPolicy),
  effects: EffectHandling(registry: core.effectRegistry, outbox: (_) => FakeOutboxStore()),
  codecs: core.codecs,
  system: core.system,
  versions: core.versions,
  security: core.security,
  languages: Languages(messages: core.messages),
  paging: core.paging,
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
  interceptors: [_Throws<D>()],
);

/// The request for [endpoint]: its method and its path, with `x` for each parameter. If the app has versions, the
/// request has the first version of the endpoint.
///
/// If you give [dots], the first parameter is [dots]. If the path has no parameter, [dots] is the last segment.
MkRequest _requestFor(Endpoint<Object?> endpoint, VersionPolicy versions, {String? dots}) {
  var first = dots != null;
  var path = endpoint.path.replaceAllMapped(RegExp(':([A-Za-z_][A-Za-z0-9_]*)'), (_) {
    if (!first) return 'x';
    first = false;
    return dots!;
  });
  if (first) path = path.endsWith('/') ? '$path${dots ?? ''}' : '$path/${dots ?? ''}';
  final request = MkRequest(endpoint.method, path);
  if (versions.isSingle) return request;
  for (final version in versions.known) {
    if (endpoint.versions.contains(version)) return request.version(version);
  }
  return request;
}

/// Whether [response] has each header of `SecureHeaders`, and no removed header.
///
/// An HTML page has the HTML policy. It must keep each fixed directive of `SecureHeaders.htmlPolicy`.
bool _hasSecureHeaders(RawResponse response) {
  final html = response.body.contentType?.toLowerCase().startsWith('text/html') ?? false;
  final policy = response.headers.first('content-security-policy') ?? '';
  final fixed = [
    for (final directive in SecureHeaders.htmlPolicy.split('; '))
      if (SecureHeaders.fixedDirectives.contains(directive.split(' ').first)) directive,
  ];
  return SecureHeaders.values.entries.every(
        (entry) => html && entry.key == 'Content-Security-Policy'
            ? fixed.every(policy.split('; ').contains)
            : response.headers.first(entry.key) == entry.value,
      ) &&
      SecureHeaders.removed.every((name) => response.headers.first(name) == null);
}

/// Whether [response] is a `500` whose problem has only issues with the code `cadence.internal`, and a request id.
bool _onlyInternal(RawResponse response) {
  if (response.status != 500) return false;
  final bytes = response.body.bytes;
  if (bytes == null || bytes.isEmpty) return true;
  final Object? problem;
  try {
    problem = jsonDecode(utf8.decode(bytes));
  } on FormatException {
    return false;
  }
  if (problem is! Map<String, Object?> || problem['requestId'] == null) return false;
  final issues = problem['issues'];
  if (issues is! List<Object?>) return true;
  return issues.every(
    (issue) => issue is Map<String, Object?> && issue['code'] == 'cadence.internal' && issue['causes'] == null,
  );
}

/// An origin that [cors] allows, or `null`. A wildcard origin gives its subdomain `check`.
String? _allowedOrigin(Cors cors) {
  final origin = cors.origins.firstOrNull;
  if (origin == null) return null;
  if (origin == '*') return 'https://check.example';
  return origin.replaceFirst('://*.', '://check.');
}

/// An interceptor that throws, so the safety net gives a `500`.
final class _Throws<R> implements Interceptor<R> {
  const _Throws();

  @override
  Future<RawResponse> intercept(Exchange<R> exchange, Next<R> next) =>
      throw StateError('expectSecureDefaults: a forced 500');
}

/// Whether the [authenticator] reads the cookies of a request. An authenticator can also implement `ReadsCookies`.
bool _readsCookies(Object? authenticator) => authenticator is ReadsCookies && authenticator.readsCookies;
