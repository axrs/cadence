import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

final class _Trusting implements Authenticator<Object?>, TrustsGateway {
  const _Trusting();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, Object? dependencies) async => const Anonymous();

  @override
  String toString() => 'Trusting';
}

void main() {
  test('refuseGatewayTrust refuses only an authenticator that trusts a gateway', () {
    expect(refuseGatewayTrust(const NoAuthenticator<Object?>(), runtime: 'shelf'), isA<Pass<void>>());
    final refused = refuseGatewayTrust(const _Trusting(), runtime: 'shelf') as Fail<void>;
    final issue = refused.issues.single;
    expect(issue.kind, isA<Inconsistent>());
    expect(issue.pointer, '/settings/authenticator');
    expect('${issue.hint}', allOf(contains('Trusting'), contains('shelf has no gateway')));
  });

  test('refuseGatewayTrustOf examines the authenticator of the app and of each route', () {
    Route<Object?, Object?> route(String name, {Authenticator<Object?>? authenticator}) => Route.handle(
      Endpoint<Object?>.get(
        '/$name',
        name: name,
        incoming: RequestContract<Object?>(name: 'Incoming$name', read: (r) => r.build(() => null)),
        authentication: .none,
        responses: const {204: ResponseSpec.empty()},
      ),
      (incoming, ctx, dependencies) async => const Reply.noContent(),
      authenticator: authenticator,
    );
    App<Object?, Object?> app({
      Authenticator<Object?>? authenticator,
      List<Route<Object?, Object?>> routes = const [],
    }) => App.build<Object?, Object?>(
      routes: [route('Ok'), ...routes],
      root: null,
      work: const UnitOfWork.none(reason: 'a test'),
      authenticator: authenticator,
    ).valueOrNull!;
    expect(refuseGatewayTrustOf(app(), runtime: 'shelf'), isA<Pass<void>>());
    final both =
        refuseGatewayTrustOf(
              app(
                authenticator: const _Trusting(),
                routes: [route('Webhook', authenticator: const _Trusting())],
              ),
              runtime: 'cadence_server',
            )
            as Fail<void>;
    expect(both.issues.map((issue) => issue.pointer), [
      '/settings/authenticator',
      '/settings/routes/Webhook/authenticator',
    ]);
  });
}
