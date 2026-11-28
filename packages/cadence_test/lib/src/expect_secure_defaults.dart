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
  final core = app.app;
  final failures = <String>[];
  void check(SecureRule rule, String route, bool passed, String message) {
    final allowed = allow[rule] ?? const <String>{};
    if (!passed && !allowed.contains(route) && !allowed.contains('*')) failures.add('${rule.name} at $route: $message');
  }

  var count = 0;
  Future<Handled> handle(MkRequest request, {App<D, D>? to}) async {
    final target = to ?? core;
    final raw = request.toRaw(codecs: target.codecs, versions: target.versions, requestId: 'req_secure_${++count}');
    return target.handle(raw.valueOrNull!);
  }

  Future<RawResponse> send(MkRequest request, {App<D, D>? to}) async => (await handle(request, to: to)).response;

  final copy = App.build<D, D>(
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
  final throwing = copy.valueOrNull;
  if (copy case Fail(:final issues)) {
    failures.add('internalErrors: the copy of the app with an interceptor that throws did not build: $issues');
  }

  for (final route in core.routes) {
    final endpoint = route.endpoint;
    final name = endpoint.name;
    final base = _requestFor(endpoint, core.versions);

    final plain = await send(base);
    check(.headers, name, _hasSecureHeaders(plain), 'the response has not got the security headers');

    if (route.hidden &&
        (name == openApiDocumentEndpoint || name == openApiViewerEndpoint) &&
        core.security.environment.resolve() == .production) {
      check(
        .publicDocs,
        name,
        endpoint.authentication != .none,
        'each caller can read the OpenAPI document in production. Give the route an authentication',
      );
    }

    if (authenticate != null && endpoint.authentication != .none) {
      final response = await send(authenticate(base));
      if (response.status != 401) {
        final success = (response.status >= 200 && response.status < 300) || response.status == 304;
        final expected = success && endpoint.cache.scope == .private ? endpoint.cache.headerValue : 'no-store';
        final actual = response.headers.first('cache-control');
        check(
          .noStore,
          name,
          actual == expected,
          'Cache-Control is ${actual ?? 'absent'}, not ${expected ?? 'absent'}',
        );
      }
    }

    if (_readsCookies(route.authenticator ?? core.authenticator) &&
        !const {'GET', 'HEAD', 'OPTIONS', 'TRACE'}.contains(endpoint.method.value) &&
        endpoint.authentication != .none &&
        !core.security.crossSite.exempt.contains(name)) {
      final caller = authenticate ?? (MkRequest request) => request;
      final response = await send(caller(base).header('sec-fetch-site', 'cross-site').header('origin', _refusedOrigin));
      check(
        .crossSite,
        name,
        response.status == 403,
        'a write from $_refusedOrigin with Sec-Fetch-Site: cross-site gave ${response.status}, not 403',
      );
    }

    if (!route.allowDotSegments) {
      for (final segment in _dotSegments) {
        final request = _requestFor(endpoint, core.versions, dots: segment);
        final handled = await handle(request);
        final status = handled.response.status;
        final node = handled.trace.terminalNode;
        final codes = [for (final issue in terminalIssues(handled.trace)) issue.code];
        check(
          .dotSegments,
          name,
          status == 400 && node == .hasDotSegments && codes.contains(Malformed.info.code),
          'the path ${request.uri.path} gave $status at ${node.wireName}, not 400 at has_dot_segments'
          '${core.security.limits.allowDotSegments ? '. RequestLimits.allowDotSegments is true' : ''}',
        );
      }
    }

    if (throwing != null) {
      final response = await send(base, to: throwing);
      check(.internalErrors, name, _onlyInternal(response), 'the 500 shows more than cadence.internal');
    }

    if (core.security.cors case final cors?) {
      final preflight = MkRequest(
        HttpMethod.options,
        base.uri.toString(),
      ).header('access-control-request-method', endpoint.method.value);
      final refused = await send(preflight.header('origin', _refusedOrigin));
      final simple = await send(base.header('origin', _refusedOrigin));
      check(
        .cors,
        name,
        refused.headers.first('access-control-allow-origin') == null &&
            simple.headers.first('access-control-allow-origin') == null,
        'the origin $_refusedOrigin is not allowed, but it got Access-Control-Allow-Origin',
      );
      if (_allowedOrigin(cors) case final origin?) {
        final allowed = await send(preflight.header('origin', origin));
        final methods = allowed.headers.first('access-control-allow-methods') ?? '';
        check(
          .cors,
          name,
          methods.split(',').map((method) => method.trim()).contains(endpoint.method.value),
          'the preflight from $origin does not list ${endpoint.method.value}: "$methods"',
        );
      }
    }

    if (endpoint.incoming.body != .none && (endpoint.authentication != .required || authenticate != null)) {
      final caller = authenticate ?? (MkRequest request) => request;
      final limit = endpoint.maxBodyBytes ?? core.security.limits.bodyBytes;
      final large = await send(caller(base.raw(List.filled(limit + 1, 0x20)).contentType('application/json')));
      check(.limits, name, large.status == 413, 'a body of ${limit + 1} bytes gave ${large.status}');
      final depth = core.security.limits.depth;
      if (depth < limit ~/ 2) {
        // Put a value in the last list. An empty list has no value at the depth of the limit.
        final nested = utf8.encode('${'[' * (depth + 1)}0${']' * (depth + 1)}');
        final deep = await send(caller(base.raw(nested).contentType('application/json')));
        check(.limits, name, deep.status == 400, 'a body ${depth + 1} levels deep gave ${deep.status}');
      }
    }
  }

  if (core.routes.isNotEmpty) {
    final first = core.routes.first.endpoint;
    final base = _requestFor(first, core.versions);
    final limits = core.security.limits;
    final longUri = await send(base.query('q', 'a' * limits.uriLength));
    check(.limits, first.name, longUri.status == 414, 'a URI that is too long gave ${longUri.status}');
    final largeHeaders = await send(base.header('x-large', 'a' * limits.headerBytes));
    check(
      .limits,
      first.name,
      largeHeaders.status == 431,
      'headers that are too large gave ${largeHeaders.status}',
    );
  }

  if (failures.isNotEmpty) {
    fail(
      'expectSecureDefaults: ${failures.length} failure(s):\n'
      '${failures.map((failure) => '  - $failure').join('\n')}\n'
      'If a failure is on purpose, give its route for the rule in allow.',
    );
  }
}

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
