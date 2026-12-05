/// The verification of a JWT: the format, the signature and the claims (RFC 7519).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'jwk.dart';
import 'jwks_cache.dart';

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

/// A token that passed the verification.
final class Jwt {
  /// Makes the token. Only [JwtVerifier] makes a token, after the verification.
  const Jwt._({required this.algorithm, required this.header, required this.claims});

  /// The algorithm of the signature.
  final JwsAlgorithm algorithm;

  /// The JOSE header.
  final Map<String, Object?> header;

  /// The claims.
  final Map<String, Object?> claims;

  /// The `sub` claim, or `null`.
  String? get subject => claims['sub'] is String ? claims['sub']! as String : null;

  /// The time of the `iat` claim, or `null`.
  DateTime? get issuedAt => _time(claims['iat']);

  /// The time of the `exp` claim.
  DateTime? get expiresAt => _time(claims['exp']);

  /// Shows the algorithm and the subject. It does not show the claims, because they can contain personal data.
  @override
  String toString() => 'Jwt(${algorithm.id}, ${subject ?? 'no subject'})';
}

/// Verifies compact JWS tokens against [rules].
final class JwtVerifier {
  /// Makes the verifier. The [clock] gives the current time.
  const JwtVerifier(this.rules, {this.clock = const Clock.system()});

  /// The maximum length of a token, in characters. A longer token is malformed.
  static const maxLength = 16 * 1024;

  /// What a token must have.
  final JwtRules rules;

  /// The source of the current time.
  final Clock clock;

  /// Verifies the [token] with a key of [keys].
  ///
  /// The verifier does these checks in this sequence, and stops at the first failure:
  ///
  /// 1. The format of the token.
  /// 2. The algorithm.
  /// 3. The key.
  /// 4. The signature.
  /// 5. The claims: issuer, audience, times, type and age.
  ///
  /// A failure is a `Fail` with `AuthenticationInvalid`, and the reason of a [JwtFailure]. This method does not throw.
  Checked<Jwt> verify(JwkSet keys, String token) {
    final parsed = _parse(token);
    if (parsed == null) return Fail(JwtFailure.malformed.issues);
    final (:header, :claims, :signed) = parsed;
    final algorithm = JwsAlgorithm.parse(header['alg']);
    if (algorithm == null || !rules.algorithms.contains(algorithm)) return Fail(JwtFailure.algorithm.issues);
    final failure = _keyFailure(keys, header, algorithm: algorithm, signed: signed) ?? _checkClaims(header, claims);
    if (failure != null) return Fail(failure.issues);
    return Pass(Jwt._(algorithm: algorithm, header: header, claims: claims));
  }

  /// Gives the header, the claims, the signed input and the signature of the [token], or `null` if it is malformed.
  ///
  /// The verifier knows no critical extension (RFC 7515, section 4.1.11). Thus a token with `crit` is malformed.
  static ({Map<String, Object?> header, Map<String, Object?> claims, ({Uint8List input, Uint8List signature}) signed})?
  _parse(String token) {
    final parts = token.length > maxLength ? const <String>[] : token.split('.');
    if (parts case [final first, final second, final third]) {
      final header = _json(first);
      final claims = _json(second);
      final signature = decodeBase64Url(third);
      if (header == null || claims == null || signature == null || signature.isEmpty) return null;
      if (header.containsKey('crit')) return null;
      final input = Uint8List.fromList(ascii.encode('$first.$second'));
      return (header: header, claims: claims, signed: (input: input, signature: signature));
    }
    return null;
  }

  /// Gives the failure if no key of the [keys] verifies the [signed] input with the [algorithm], or `null`.
  ///
  /// If the [header] has a `kid`, only the keys with that id can verify the token.
  static JwtFailure? _keyFailure(
    JwkSet keys,
    Map<String, Object?> header, {
    required JwsAlgorithm algorithm,
    required ({Uint8List input, Uint8List signature}) signed,
  }) {
    final keyId = header['kid'];
    final candidates = [
      for (final key in keys.keys)
        if ((keyId == null || key.keyId == keyId) && key.supports(algorithm)) key,
    ];
    if (candidates.isEmpty) return .unknownKey;
    if (!candidates.any((key) => key.verify(algorithm, signed.input, signed.signature))) return .signature;
    return null;
  }

  /// Verifies the [token] with a key of the [cache].
  ///
  /// If the cache does not know the key of the token, the cache fetches the keys again, and the verifier tries one more
  /// time. The cache limits these fetches. If the cache has no keys, the result is the `Fail` of the fetch, for example
  /// `UpstreamFailed`. This method does not throw.
  Future<Checked<Jwt>> verifyFrom(JwksCache cache, String token) async {
    final keys = await cache.keys();
    if (keys case Fail(:final issues)) return Fail(issues);
    final first = verify(keys.valueOrNull!, token);
    if (!_isUnknownKey(first)) return first;
    return switch (await cache.refresh()) {
      Pass(value: final fresh) when !identical(fresh, keys.valueOrNull) => verify(fresh, token),
      Pass() || Fail() => first,
    };
  }

  static final _unknownKey = JwtFailure.unknownKey.reason;

  static bool _isUnknownKey(Checked<Jwt> checked) =>
      checked.issuesOrNull?.any(
        (issue) => issue.kind is AuthenticationInvalid && (issue.kind as AuthenticationInvalid).reason == _unknownKey,
      ) ??
      false;

  JwtFailure? _checkClaims(Map<String, Object?> header, Map<String, Object?> claims) {
    if (claims['iss'] != rules.issuer) return .issuer;
    if (!_hasAudience(claims)) return .audience;
    final now = clock.now();
    if (_timeFailure(claims, now) case final failure?) return failure;
    if (rules.type case final type? when !type._matches(header, claims)) return .tokenType;
    final issuedAt = _time(claims['iat']);
    if (rules.maxTokenAge case final maxAge?) {
      if (issuedAt == null || now.difference(issuedAt) > maxAge + rules.clockSkew) return .tooOld;
    }
    return null;
  }

  /// `true` if the audience claim of the [claims] has an audience that the rules accept.
  bool _hasAudience(Map<String, Object?> claims) {
    final audiences = switch (claims[rules.audienceClaim]) {
      final String one => [one],
      final List<Object?> many => many,
      _ => const <Object?>[],
    };
    final accepted = {rules.audience, ...rules.otherAudiences};
    return audiences.any(accepted.contains);
  }

  /// Gives the failure if the token of the [claims] is expired or not valid yet at [now], with the clock skew.
  JwtFailure? _timeFailure(Map<String, Object?> claims, DateTime now) {
    final latest = now.add(rules.clockSkew);
    final expiresAt = _time(claims['exp']);
    if (expiresAt == null || !expiresAt.isAfter(now.subtract(rules.clockSkew))) return .expired;
    final times = [_time(claims['nbf']), _time(claims['iat']), _time(claims['auth_time'])];
    if (times.any((time) => time != null && time.isAfter(latest))) return .notYetValid;
    return null;
  }
}

/// Decodes a base64url part that contains a JSON object. Gives `null` if the part is not correct.
Map<String, Object?>? _json(String part) {
  final bytes = decodeBase64Url(part);
  if (bytes == null) return null;
  try {
    final decoded = jsonDecode(utf8.decode(bytes));
    return decoded is Map<String, Object?> ? decoded : null;
  } on FormatException {
    return null;
  }
}

/// Gives the time of a NumericDate claim (seconds since the epoch).
///
/// If the value is not a number, or is out of the range of [DateTime], gives `null`.
DateTime? _time(Object? value) => value is num && value.isFinite && value.abs() <= _maxSeconds
    ? .fromMillisecondsSinceEpoch((value * Duration.millisecondsPerSecond).round(), isUtc: true)
    : null;

/// The largest number of seconds that [DateTime] can show.
const _maxSeconds = 8640000000000;
