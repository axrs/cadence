import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

final issuer = Uri.parse('https://id.example/realms/shop');

/// A fetch that gives [documents] by the location, and keeps the locations.
JwksFetch fetchOf(Map<String, Object?> documents, List<Uri> calls) => (uri) async {
  calls.add(uri);
  final document = documents['$uri'];
  return document == null
      ? Fail(Issues.single(const UpstreamFailed('jwks', upstreamStatus: 404)))
      : Pass(JwksResponse(document));
};

Map<String, Object?> configuration([Map<String, Object?> changes = const {}]) => {
  'issuer': 'https://id.example/realms/shop',
  'jwks_uri': 'https://id.example/realms/shop/certs',
  'id_token_signing_alg_values_supported': ['RS256', 'HS256', 'ES256'],
  ...changes,
};

const discoveryUri = 'https://id.example/realms/shop/.well-known/openid-configuration';

void main() {
  test('discovery reads the issuer, the keys location and the algorithms', () async {
    final calls = <Uri>[];
    final checked = await Oidc.discover<String>(
      issuer: issuer,
      audience: 'shop-api',
      fetch: fetchOf({discoveryUri: configuration()}, calls),
    );
    final authenticator = checked.valueOrNull!;
    expect((authenticator.rules.issuer, authenticator.rules.audience), ('https://id.example/realms/shop', 'shop-api'));
    expect(authenticator.rules.algorithms, {JwsAlgorithm.rs256, JwsAlgorithm.es256});
    expect('${authenticator.jwks.uri}', 'https://id.example/realms/shop/certs');
    expect(calls, [Uri.parse(discoveryUri)]);
  });

  test('a different issuer, no jwks_uri and no accepted algorithm give every issue', () async {
    final checked = await Oidc.discover<String>(
      issuer: issuer,
      audience: 'shop-api',
      fetch: fetchOf({
        discoveryUri: configuration({
          'issuer': 'https://id.example/realms/shop/',
          'jwks_uri': null,
          'id_token_signing_alg_values_supported': ['HS256'],
        }),
      }, []),
    );
    expect(
      [for (final issue in checked.issuesOrNull!) (issue.code, issue.at.pointer)],
      [
        ('cadence.not_one_of', '/issuer'),
        ('cadence.required', '/jwks_uri'),
        ('cadence.not_one_of', '/id_token_signing_alg_values_supported'),
      ],
    );
  });

  test('a failed fetch of the discovery document is a Fail', () async {
    final checked = await Oidc.discover<String>(issuer: issuer, audience: 'shop-api', fetch: fetchOf({}, []));
    expect(checked.issuesOrNull!.single.code, 'cadence.upstream_failed');
  });
}
