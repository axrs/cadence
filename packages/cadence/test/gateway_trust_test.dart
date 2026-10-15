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
}
