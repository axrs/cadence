/// OpenID Connect discovery: it finds the keys and the algorithms of an issuer.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'bearer_jwt_authenticator.dart';
import 'http_jwks_fetch.dart';
import 'jwk.dart';
import 'jwks_cache.dart';
import 'jwt_verifier.dart';
import 'local_issuer.dart';

/// Makes a [BearerJwtAuthenticator] for an OpenID Connect issuer.
abstract final class Oidc {
  /// Makes an authenticator for the tokens of a [LocalIssuer], with no discovery and no network.
  ///
  /// The authenticator gets the keys from the [issuer] in memory. The verification code is the real code.
  static BearerJwtAuthenticator<D> forTest<D>(
    LocalIssuer issuer, {
    ResolveUser<D>? resolveUser,
    String scopesClaim = 'scope',
    CredentialKindOf? kindOf,
  }) => BearerJwtAuthenticator<D>(
    rules: issuer.rules,
    jwks: JwksCache(issuer.jwksUri, fetch: issuer.fetch, clock: issuer.clock),
    resolveUser: resolveUser,
    scopesClaim: scopesClaim,
    tenantClaim: issuer.tenantClaim,
    kindOf: kindOf ?? (_) => CredentialKind.user,
    clock: issuer.clock,
  );

  /// Reads the discovery document of [issuer] (`/.well-known/openid-configuration`) one time.
  ///
  /// The document gives the `jwks_uri` and the algorithms of the issuer. The verifier accepts only the algorithms
  /// that are in [algorithms] and also in the document.
  ///
  /// Call this method before `App.build`, for example when you make the root of the app. The result is a `Fail` if:
  ///
  /// - The fetch fails.
  /// - The `issuer` of the document is not equal to [issuer]. A different trailing slash is a frequent error.
  /// - The document has no `jwks_uri`.
  /// - The issuer uses no algorithm that the verifier accepts.
  ///
  /// The [fetch] function gets the discovery document and the keys. This method does not throw.
  static Future<Checked<BearerJwtAuthenticator<D>>> discover<D>({
    required Uri issuer,
    required String audience,
    JwksFetch? fetch,
    ResolveUser<D>? resolveUser,
    String scopesClaim = 'scope',
    String? tenantClaim,
    CredentialKindOf? kindOf,
    JwtType? type,
    Duration? maxTokenAge,
    Set<JwsAlgorithm> algorithms = const {
      JwsAlgorithm.rs256,
      JwsAlgorithm.ps256,
      JwsAlgorithm.es256,
      JwsAlgorithm.edDsa,
    },
    JwksPolicy jwksPolicy = const JwksPolicy(),
    String? realm,
    Clock clock = const Clock.system(),
  }) async {
    final get = fetch ?? httpJwksFetch();
    final path = issuer.path.endsWith('/') ? issuer.path : '${issuer.path}/';
    final location = issuer.replace(path: '$path.well-known/openid-configuration');
    final document = await get(location);
    return document.andThen((response) {
      final Object? data = response.document;
      final config = data is Map<String, Object?> ? data : const <String, Object?>{};
      final issues = <Issue>[];
      final named = config['issuer'];
      if (named != '$issuer') {
        issues.add(Issue(NotOneOf(['$issuer']), at: IssuePath.root / 'issuer'));
      }
      final jwksUri = config['jwks_uri'] is String ? Uri.tryParse(config['jwks_uri']! as String) : null;
      if (jwksUri == null || !jwksUri.hasScheme) {
        issues.add(Issue(const Required(), at: IssuePath.root / 'jwks_uri'));
      }
      final supported = switch (config['id_token_signing_alg_values_supported']) {
        final List<Object?> ids => {for (final id in ids) ?JwsAlgorithm.parse(id)},
        _ => algorithms,
      };
      final accepted = algorithms.intersection(supported);
      if (accepted.isEmpty) {
        issues.add(
          Issue(
            NotOneOf([for (final algorithm in algorithms) algorithm.id]),
            at: IssuePath.root / 'id_token_signing_alg_values_supported',
          ),
        );
      }
      if (issues.isNotEmpty) return Fail(Issues.of(issues.first, issues.skip(1)));
      return Pass(
        BearerJwtAuthenticator<D>(
          rules: JwtRules(
            issuer: '$issuer',
            audience: audience,
            algorithms: accepted,
            type: type,
            maxTokenAge: maxTokenAge,
          ),
          jwks: JwksCache(jwksUri!, fetch: get, policy: jwksPolicy, clock: clock),
          resolveUser: resolveUser,
          scopesClaim: scopesClaim,
          tenantClaim: tenantClaim,
          kindOf: kindOf ?? (_) => CredentialKind.user,
          realm: realm,
          clock: clock,
        ),
      );
    });
  }
}
