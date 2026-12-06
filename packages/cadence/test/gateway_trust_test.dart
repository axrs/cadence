import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

final class _Trusting implements Authenticator<Object?>, TrustsGateway {
  const _Trusting();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, Object? deps) async => const Anonymous();

  @override
  String toString() => 'Trusting';
}

/// A route at `/[name]` with the [authenticator].
Route<Object?, Object?> trustRoute(String name, {Authenticator<Object?>? authenticator}) => Route.handle(
  Endpoint<Object?>.get(
    '/$name',
    name: name,
    incoming: RequestContract<Object?>(name: 'Incoming$name', read: (r) => r.build(() => null)),
    authentication: .none,
    responses: const {204: ResponseSpec.empty()},
  ),
  (incoming, ctx, deps) async => const Reply.noContent(),
  authenticator: authenticator,
);

/// Builds an app with the route `Ok`, the [routes] and the [authenticator].
App<Object?, Object?> trustApp({
  Authenticator<Object?>? authenticator,
  List<Route<Object?, Object?>> routes = const [],
}) => App.build<Object?, Object?>(
  routes: [trustRoute('Ok'), ...routes],
  root: null,
  work: const UnitOfWork.none(reason: 'a test'),
  authenticator: authenticator,
).valueOrNull!;

void main() {
  test('refuseGatewayTrust refuses only an authenticator that trusts a gateway', () {
    expect(refuseGatewayTrust(const NoAuthenticator<Object?>(), runtime: 'shelf'), isA<Pass<void>>());
    final refused = refuseGatewayTrust(const _Trusting(), runtime: 'shelf') as Fail<void>;
    final issue = refused.issues.single;
    expect(issue.kind, isA<Inconsistent>());
    expect(issue.pointer, '/settings/authenticator');
    expect('${issue.hint}', allOf(contains('Trusting'), contains('shelf has no gateway')));
  });

  test('refuseGatewayTrustOf passes for an app with no trusted gateway', () {
    expect(refuseGatewayTrustOf(trustApp(), runtime: 'shelf'), isA<Pass<void>>());
  });

  test('refuseGatewayTrustOf examines the authenticator of the app and of each route', () {
    final both = refuseGatewayTrustOf(
      trustApp(
        authenticator: const _Trusting(),
        routes: [trustRoute('Webhook', authenticator: const _Trusting())],
      ),
      runtime: 'cadence_server',
    );
    expect((both as Fail<void>).issues.map((issue) => issue.pointer), [
      '/settings/authenticator',
      '/settings/routes/Webhook/authenticator',
    ]);
  });
}
