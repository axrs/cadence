import 'package:cadence/cadence.dart' hide RequestContext;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_dart_frog/cadence_dart_frog.dart';
import 'package:test/test.dart';

/// An authenticator that trusts the claims of a gateway, as `GatewayClaimsAuthenticator` of Lambda does.
final class _Trusting implements Authenticator<Object?>, TrustsGateway {
  const _Trusting();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, Object? dependencies) async => const Anonymous();
}

Checked<App<Object?, Object?>> build() => App.build<Object?, Object?>(
  routes: const [],
  root: null,
  work: const UnitOfWork.none(reason: 'a test app'),
  authenticator: const _Trusting(),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
);

void main() {
  test('CadenceHost refuses an authenticator that trusts a gateway', () async {
    final err = StringBuffer();
    final host = CadenceHost<Object?, Object?>(build, out: StringBuffer(), err: err);
    final issue = (await host.app()).issuesOrNull!.single;
    expect(issue.kind, isA<Inconsistent>());
    expect(issue.pointer, '/settings/authenticator');
    expect('$err', contains('dart_frog has no gateway'));
  });
}
