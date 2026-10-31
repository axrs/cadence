/// A mock of an app: each handler gives a documented response of its endpoint.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// A handler that gives a documented response of its endpoint, and does no work.
///
/// [mockApp] puts one in each route. The response has the [status]. Its body is the first example of the response,
/// or a sample of its contract with the [seed]. The same [seed] gives the same body.
final class MockHandler extends ActionHandler<Object?> {
  /// Makes the handler that gives the [status] of the [endpoint].
  const MockHandler(this.endpoint, this.status, {this.seed = 0});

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
  static Checked<Payload> payloadOf(Endpoint<Object?> endpoint, int status, ApiVersion version, {int seed = 0}) {
    final spec = endpoint.responses[status];
    if (spec == null) {
      return Fail(Issues.single(NoSample(endpoint.name, 'the endpoint documents no response with the status $status')));
    }
    final contract = spec.contractFor(version);
    if (contract == null) return const Pass(Payload.empty);
    final value = switch (spec.examples.values.firstOrNull) {
      final example? => contract.parse(example),
      null => contract.samples(count: 1, seed: seed).map((values) => values.firstOrNull),
    };
    return value.map(
      (body) => spec.streams ? StreamedPayload(contract, Stream.value(Pass(body))) : Contracted(body, contract),
    );
  }

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async => switch (payloadOf(
    endpoint,
    status,
    ctx.version,
    seed: seed,
  )) {
    Pass(value: final payload) => Reply.status(status, payload),
    Fail(:final issues) => Reply.reject(issues),
  };
}

/// Gives a mock of the [app]: the same routes, contracts, authentication and negotiation, with each handler
/// replaced.
///
/// The handler of each route gives the default response of its endpoint: the lowest documented status below `400`
/// that is not a problem. The body is the first example of the response, or a sample of its contract with the [seed].
/// A request still goes through its contract, so a wrong request gets the same `422` as from the real app.
///
/// A hidden route keeps its real handler, for example the OpenAPI document and the admin routes. Each other route
/// uses `WorkScope.none`, so the mock begins no unit of work and changes no store. If an endpoint has no
/// default status, or if the mock cannot make its body, the result is a `Fail` with an issue for each route. This
/// function does no I/O and does not throw.
Checked<App<R, D>> mockApp<R, D>(App<R, D> app, {int seed = 0}) {
  final startup = StartupIssues();
  for (final route in app.routes.where((each) => !each.hidden)) {
    final endpoint = route.endpoint;
    final status = MockHandler.defaultStatusOf(endpoint);
    if (status == null) {
      startup.route(endpoint.name, NoSample(endpoint.name, 'no status'), 'the endpoint documents no status below 400');
      continue;
    }
    final spec = endpoint.responses[status]!;
    final versions = spec.isByVersion ? [for (final (version, _) in spec.versions) version] : app.versions.known;
    for (final version in versions) {
      if (MockHandler.payloadOf(endpoint, status, version, seed: seed) case Fail(:final issues)) {
        for (final issue in issues) {
          startup.route(
            endpoint.name,
            issue.kind,
            'the mock cannot make the body of $status: ${issue.hint ?? issue.at}',
          );
        }
      }
    }
  }
  if (startup.hasErrors) return startup.finish(() => app);
  return app.mapRoutes(
    (route) => route.hidden
        ? route
        : Route<Object?, D>.of(
            route.endpoint,
            (_) => MockHandler(route.endpoint, MockHandler.defaultStatusOf(route.endpoint)!, seed: seed),
            authenticator: route.authenticator,
            work: const WorkOptions(scope: .none),
            hidden: route.hidden,
            devOnly: route.devOnly,
          ),
  );
}
