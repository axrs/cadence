part of 'jwt_verifier.dart';

/// Why the verifier refused a token. The `reason` of `AuthenticationInvalid` is the [reason] of the failure.
///
/// Only the trace and the logs show the reason. The client gets only `cadence.authentication_invalid`.
enum JwtFailure {
  /// The token is not a correct compact JWS.
  malformed('malformed'),

  /// The verifier does not accept the `alg` of the token.
  algorithm('algorithm'),

  /// The key set has no key for the `kid` and the `alg` of the token.
  unknownKey('unknown_key'),

  /// The signature is not correct.
  signature('signature'),

  /// The `iss` claim is not the issuer of the rules.
  issuer('issuer'),

  /// The `aud` claim does not contain the audience of the rules.
  audience('audience'),

  /// The `exp` claim is in the past, or the token has no `exp` claim.
  expired('expired'),

  /// The `nbf`, `iat` or `auth_time` claim is in the future.
  notYetValid('not_yet_valid'),

  /// The token is not of the type that the rules need.
  tokenType('token_type'),

  /// The token is older than the maximum age of the rules.
  tooOld('too_old');

  const JwtFailure(this.reason);

  /// The value of `AuthenticationInvalid.reason`.
  final String reason;

  /// The issues of this failure. The status is `401`.
  Issues get issues => .single(AuthenticationInvalid(reason));
}

/// The type of token that the rules need.
sealed class JwtType {
  const JwtType();

  /// The `typ` header must be [type], for example `at+jwt` (RFC 9068). The comparison ignores the case and an
  /// `application/` prefix.
  const factory JwtType.header(String type) = _HeaderType;

  /// The claim [name] must be [value], for example `token_use` must be `access`.
  const factory JwtType.claim(String name, String value) = _ClaimType;

  bool _matches(Map<String, Object?> header, Map<String, Object?> claims);
}

final class _HeaderType extends JwtType {
  const _HeaderType(this.type);

  final String type;

  @override
  bool _matches(Map<String, Object?> header, Map<String, Object?> claims) {
    if (header['typ'] case final String typ) {
      final normal = typ.toLowerCase();
      final expected = type.toLowerCase();
      return normal == expected || normal == 'application/$expected';
    }
    return false;
  }
}

final class _ClaimType extends JwtType {
  const _ClaimType(this.name, this.value);

  final String name;
  final String value;

  @override
  bool _matches(Map<String, Object?> header, Map<String, Object?> claims) => claims[name] == value;
}

/// What a token must have to pass the verification.
final class JwtRules {
  /// Makes the rules.
  ///
  /// The [issuer] and the [audience] are necessary. The verifier compares the `iss` claim with [issuer] exactly.
  const JwtRules({
    required this.issuer,
    required this.audience,
    this.otherAudiences = const {},
    this.audienceClaim = 'aud',
    this.algorithms = const {JwsAlgorithm.rs256, JwsAlgorithm.ps256, JwsAlgorithm.es256, JwsAlgorithm.edDsa},
    this.clockSkew = const Duration(seconds: 60),
    this.type,
    this.maxTokenAge,
  });

  /// The issuer of the tokens.
  final String issuer;

  /// The audience that the [audienceClaim] must contain.
  final String audience;

  /// The other audiences that the verifier accepts, for example the other client ids of an app.
  final Set<String> otherAudiences;

  /// The claim with the audience. It is `aud` for most providers. Cognito access tokens use `client_id`.
  final String audienceClaim;

  /// The algorithms that the verifier accepts.
  final Set<JwsAlgorithm> algorithms;

  /// The time difference between the clocks that the verifier accepts for `exp`, `nbf` and `iat`.
  final Duration clockSkew;

  /// The type of token that the verifier accepts, or `null` for each type.
  final JwtType? type;

  /// The maximum age of a token from its `iat` claim, or `null` for no maximum. If you give a maximum, a token must
  /// have an `iat` claim.
  final Duration? maxTokenAge;
}
