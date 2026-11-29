/// A mock of an app: each handler gives a documented response of its endpoint.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// A handler that gives a documented response of its endpoint, and does no work.
///
/// [mockApp] puts one in each route. The response has the [status]. Its body is the first example of the response,
/// or a sample of its contract with the [seed]. The same [seed] gives the same body.
final class MockServerHandler extends ActionHandler<Object?> {
  /// Makes the handler that gives the [status] of the [endpoint].
  const MockServerHandler(this.endpoint, this.status, {this.seed = 0});

  /// The endpoint of the route.
  final Endpoint<Object?> endpoint;

  /// The status of the response.
  final int status;

  /// The seed of the samples.
  final int seed;

  /// Gives the status of the default response of [endpoint]: the lowest documented status below `400` that is not a
  /// problem. If there is no such status, gives `null`.
  static int? defaultStatusOf(Endpoint<Object?> endpoint) {
    final statuses = [
      for (final MapEntry(key: status, value: spec) in endpoint.responses.entries)
        if (status < 400 && !spec.isProblem) status,
    ]..sort();
    return statuses.firstOrNull;
  }

  /// Gives the payload of the [status] of [endpoint] in the [version], or the issues if there is no body to give.
  ///
  /// If you give an [example], the body is the example with this name. If the response has no example with this
  /// name, the result is a `Fail` with `Malformed` that lists the names.
  static Checked<Payload> payloadOf(
    Endpoint<Object?> endpoint,
    int status,
    ApiVersion version, {
    int seed = 0,
    String? example,
  }) {
    final spec = endpoint.responses[status];
    if (spec == null) {
      return Fail(Issues.single(NoSample(endpoint.name, 'the endpoint documents no response with the status $status')));
    }
    final contract = spec.contractFor(version);
    if (contract == null) return const Pass(Payload.empty);
    if (example != null && !spec.examples.containsKey(example)) {
      final names = spec.examples.isEmpty ? 'none' : spec.examples.keys.join(', ');
      return Fail(_prefer('The response $status has no example "$example". The examples are: $names.'));
    }
    final value = switch (example == null ? spec.examples.values.firstOrNull : spec.examples[example]) {
      final data? => contract.parse(data),
      null => contract.samples(count: 1, seed: seed).map((values) => values.firstOrNull),
    };
    return value.map(
      (body) => spec.streams ? StreamedPayload(contract, Stream.value(Pass(body))) : Contracted(body, contract),
    );
  }

  /// Gives each status that the [endpoint] documents, from its responses and from its issues, in order.
  static List<int> statusesOf(Endpoint<Object?> endpoint) => {
    ...endpoint.responses.keys,
    for (final info in endpoint.issues) info.status,
  }.toList()..sort();

  /// Answers with the status and the example that the header `Prefer` of the request chooses.
  ///
  /// `Prefer: code=404` gives the documented status `404`. For a problem status, the problem has the first issue
  /// kind with this status. `Prefer: example=lamp` gives the example `lamp` of the response. A status or an example
  /// that the endpoint does not document gives `400` with `Malformed`, and the hint lists the documented values.
  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async {
    final preference = _Preference.of(ctx.headers.values('prefer'));
    final code = preference.code;
    final chosen = code == null ? status : int.tryParse(code);
    final statuses = statusesOf(endpoint);
    if (chosen == null || !statuses.contains(chosen)) {
      return Reply.reject(
        _prefer(
          'The endpoint does not document the status ${code ?? status}. The statuses are: ${statuses.join(', ')}.',
        ),
      );
    }
    return _replyOf(chosen, ctx, example: preference.example);
  }

  /// Gives the reply with the [chosen] status: a sample body, or the problem of the first issue kind of the status.
  Reply _replyOf(int chosen, RequestContext ctx, {required String? example}) {
    final spec = endpoint.responses[chosen];
    if (spec != null && !spec.isProblem) {
      return switch (payloadOf(endpoint, chosen, ctx.version, seed: seed, example: example)) {
        Pass(value: final payload) => Reply.status(chosen, payload),
        Fail(:final issues) => Reply.reject(issues),
      };
    }
    final kinds = [...?spec?.issues, ...endpoint.issues.where((info) => info.status == chosen)];
    final info = kinds.firstOrNull;
    if (info == null) return Reply.reject(_prefer('The status $chosen has no issue kind.'));
    return Reply.reject(Issues.single(MockServerIssue(info)), status: spec == null ? null : chosen);
  }
}

/// An issue of a documented kind, with no parameters, that a [MockServerHandler] gives for `Prefer: code=`.
final class MockServerIssue extends DomainIssue {
  /// Makes the issue of the kind that [info] describes.
  MockServerIssue(IssueInfo<IssueKind> info) : descriptor = IssueInfo<MockServerIssue>(info.code, status: info.status);

  @override
  final IssueInfo<MockServerIssue> descriptor;

  @override
  Map<String, Object?> get params => const {};

  @override
  String toString() => 'MockServerIssue($code)';
}

/// The issues of a header `Prefer` that the mock cannot apply, with the [reason].
Issues _prefer(String reason) =>
    .single(const Malformed('prefer'), source: .header, at: IssuePath.root / 'prefer', hint: Because(reason));

/// The values of the header `Prefer` that a mock reads: `code` and `example`.
final class _Preference {
  const _Preference({this.code, this.example});

  /// Reads the [values] of the header, for example `code=404, example="lamp"`.
  factory _Preference.of(List<String> values) {
    String? code;
    String? example;
    for (final token in values.expand((value) => value.split(RegExp('[,;]')))) {
      final equals = token.indexOf('=');
      if (equals < 0) continue;
      final name = token.substring(0, equals).trim().toLowerCase();
      final value = token.substring(equals + 1).trim().replaceAll('"', '');
      switch (name) {
        case 'code':
          code = value;
        case 'example':
          example = value;
      }
    }
    return .new(code: code, example: example);
  }

  /// The status that the client wants, as text.
  final String? code;

  /// The name of the example that the client wants.
  final String? example;

  @override
  String toString() => '_Preference(code: ${code ?? '-'}, example: ${example ?? '-'})';
}

/// Gives a mock of the [app]: the same routes, contracts, authentication and negotiation, with each handler
/// replaced.
///
/// The handler of each route gives the default response of its endpoint: the lowest documented status below `400`
/// that is not a problem. The body is the first example of the response, or a sample of its contract with the [seed].
/// A request still goes through its contract, so a wrong request gets the same `422` as from the real app.
///
/// A hidden route keeps its real handler, for example the OpenAPI document and the admin routes. Each other route
/// uses `WorkScope.none`, so the mock begins no unit of work and changes no store. If an endpoint has preconditions,
/// the mock has no state: the first tag of `If-Match` is the current tag. Thus a request with `If-Match` meets the
/// preconditions, and a request without it gets `428`. An endpoint can have no default status, or the mock can fail
/// to make its body. Then the result is a `Fail` with an issue for each route. This
/// function does no I/O and does not throw.
Checked<App<R, D>> mockApp<R, D>(App<R, D> app, {int seed = 0}) {
  final startup = StartupIssues();
  for (final route in app.routes.where((each) => !each.hidden)) {
    _checkMock(startup, route.endpoint, (known: app.versions.known, seed: seed));
  }
  if (startup.hasErrors) return startup.finish(() => app);
  return app.mapRoutes((route) => route.hidden ? route : _mockRoute(route, seed: seed));
}

/// Adds an issue if the [endpoint] documents no status below 400, or if the mock cannot make a body for a
/// version.
void _checkMock(StartupIssues startup, Endpoint<Object?> endpoint, ({List<ApiVersion> known, int seed}) of) {
  final status = MockServerHandler.defaultStatusOf(endpoint);
  if (status == null) {
    return startup.route(
      endpoint.name,
      NoSample(endpoint.name, 'no status'),
      'the endpoint documents no status below 400.',
    );
  }
  final spec = endpoint.responses[status]!;
  final versions = spec.isByVersion ? [for (final (version, _) in spec.versions) version] : of.known;
  for (final version in versions) {
    if (MockServerHandler.payloadOf(endpoint, status, version, seed: of.seed) case Fail(:final issues)) {
      for (final issue in issues) {
        startup.route(endpoint.name, issue.kind, 'the mock cannot make the body of $status: ${_where(issue)}.');
      }
    }
  }
}

/// Gives the hint of the [issue], or its place if it has no hint.
String _where(Issue issue) => '${issue.hint ?? issue.at}';

/// Gives the [route] with a mock handler in place of its own handler. The route keeps its other settings.
Route<Object?, D> _mockRoute<D>(Route<Object?, D> route, {required int seed}) => Route<Object?, D>.of(
  route.endpoint,
  (_) => switch (MockServerHandler(route.endpoint, MockServerHandler.defaultStatusOf(route.endpoint)!, seed: seed)) {
    // The engine refuses preconditions on an action. A resource mock meets them.
    final mock when route.endpoint.preconditions != .none => _MockResource(mock),
    final mock => mock,
  },
  authenticator: route.authenticator,
  work: const WorkOptions(scope: .none),
  hidden: route.hidden,
  devOnly: route.devOnly,
  neverShed: route.neverShed,
  allowDotSegments: route.allowDotSegments,
);

/// A [MockServerHandler] for an endpoint with preconditions. The engine compares the tags of a resource handler only.
final class _MockResource extends ResourceHandler<Object?, String?> {
  const _MockResource(this.mock);

  final MockServerHandler mock;

  /// Finds a resource with the first tag of `If-Match` as its tag. If the request has no tag, the tag is `null`.
  @override
  Future<Lookup<String?>> load(Object? incoming, RequestContext ctx) async {
    final first = ctx.headers.values('if-match').expand((value) => value.split(',')).firstOrNull?.trim();
    return Lookup.found(first == null || first == '*' ? null : first);
  }

  @override
  String? etag(String? resource) => resource;

  @override
  Future<Reply> handleFound(Object? incoming, String? resource, RequestContext ctx) => mock.handle(incoming, ctx);
}
