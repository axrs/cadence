part of 'expect_secure_defaults.dart';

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
