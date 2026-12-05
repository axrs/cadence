/// An authenticator for `Authorization: Bearer <JWT>`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'any_of.dart';
import 'credential_scheme.dart';
import 'jwks_cache.dart';
import 'jwt_verifier.dart';

/// Gives the kind of credential of a verified token.
typedef CredentialKindOf = CredentialKind Function(Jwt jwt);

/// Authenticates a caller with a JWT in the `Authorization` header.
///
/// The authenticator verifies the token with [rules] and the keys of [jwks]. Then it makes an `Identity`:
///
/// | `Identity` | From |
/// |---|---|
/// | `subject` | the `sub` claim |
/// | `issuer` | `JwtRules.issuer` |
/// | `kind` | [kindOf], `CredentialKind.user` by default |
/// | `scopes` | the [scopesClaim], a text with spaces or a list, and the values of the [groupsClaim] |
/// | `tenant` | the [tenantClaim], if you give one |
/// | `authenticatedAt` | the `auth_time` claim |
/// | `claims` | all the claims |
/// | `user` | [resolveUser], if you give one |
///
/// A request without a `Bearer` credential is `Anonymous`. A token that is not correct is `Refused` with
/// `AuthenticationInvalid`, and the `401` has `WWW-Authenticate: Bearer error="invalid_token"`.
base class BearerJwtAuthenticator<D> implements RecognisingAuthenticator<D> {
  /// Makes the authenticator.
  BearerJwtAuthenticator({
    required this.rules,
    required this.jwks,
    this.resolveUser,
    this.scopesClaim = 'scope',
    this.groupsClaim,
    this.tenantClaim,
    this.kindOf = user,
    this.realm,
    Clock clock = const Clock.system(),
  }) : _verifier = JwtVerifier(rules, clock: clock);

  /// What a token must have.
  final JwtRules rules;

  /// The keys of the issuer.
  final JwksCache jwks;

  /// Finds the user of the app for the subject, or `null` for no user.
  ///
  /// If the result is `Pass(null)`, the caller gets `403` with `IdentityUnresolvable`.
  final ResolveUser<D>? resolveUser;

  /// The claim with the scopes, for example `scope`, `scp` or `permissions`.
  final String scopesClaim;

  /// A claim with more scopes, for example the groups or the roles of the caller, or `null`.
  final String? groupsClaim;

  /// The claim with the tenant of the caller, or `null` if the app has no tenants.
  final String? tenantClaim;

  /// Gives the kind of credential of a token.
  final CredentialKindOf kindOf;

  /// The `realm` of the challenge, or `null` for no realm.
  final String? realm;

  final JwtVerifier _verifier;

  /// The default of [kindOf]: each token is of a user.
  static CredentialKind user(Jwt jwt) => .user;

  /// The challenge of a request with no token.
  @override
  List<String> get challenges => [realm == null ? 'Bearer' : 'Bearer realm="$realm"'];

  /// Whether the request has one `Authorization: Bearer` header with a token in the shape of a JWT: three parts
  /// with a dot between them.
  @override
  bool recognises(RawRequest request) => switch (request.headers.values('authorization')) {
    [final value] => credentialOf('bearer', value)?.split('.').length == 3,
    _ => false,
  };

  /// The challenge of a token that is not correct (RFC 6750, section 3).
  List<String> get _invalid => [
    realm == null ? 'Bearer error="invalid_token"' : 'Bearer realm="$realm", error="invalid_token"',
  ];

  @override
  Future<AuthOutcome> authenticate(RawRequest request, D deps) async {
    final values = request.headers.values('authorization');
    final bearer = [
      for (final value in values) ?credentialOf('bearer', value),
    ];
    if (bearer.isEmpty) return Anonymous(challenges: challenges);
    if (values.length > 1 || !_token68.hasMatch(bearer.single)) return _refuse(JwtFailure.malformed.issues);

    switch (await _verifier.verifyFrom(jwks, bearer.single)) {
      case Fail(:final issues):
        // The engine adds the challenge only to a `401`. A failure of the key fetch is not a `401`.
        return _refuse(issues);
      case Pass(value: final jwt):
        return _authenticated(deps, jwt);
    }
  }

  /// Gives the outcome of the verified [jwt]: its subject must not be empty, and [resolveUser] must find its user.
  Future<AuthOutcome> _authenticated(D deps, Jwt jwt) async {
    final subject = jwt.subject;
    if (subject == null || subject.isEmpty) return _refuse(JwtFailure.malformed.issues);
    if (resolveUser case final resolve?) {
      return switch (await resolve(subject, deps)) {
        Fail(:final issues) => Refused(issues),
        Pass(value: null) => Refused(Issues.single(const IdentityUnresolvable())),
        Pass(:final value) => Authenticated(_identityOf(jwt, subject, user: value)),
      };
    }
    return Authenticated(_identityOf(jwt, subject, user: null));
  }

  /// Gives the identity of the [subject] of the [jwt], with its [user].
  Identity _identityOf(Jwt jwt, String subject, {required Object? user}) {
    final authTime = jwt.claims['auth_time'];
    return Identity(
      subject: subject,
      issuer: rules.issuer,
      kind: kindOf(jwt),
      scopes: {
        ..._scopes(jwt.claims[scopesClaim]),
        if (groupsClaim case final groups?) ..._scopes(jwt.claims[groups]),
      },
      tenant: tenantClaim == null ? null : _text(jwt.claims[tenantClaim]),
      // A time out of the range of a `DateTime` gives no time, so the authenticator does not throw.
      authenticatedAt: authTime is int && authTime.abs() <= _maxSeconds
          ? .fromMillisecondsSinceEpoch(authTime * Duration.millisecondsPerSecond, isUtc: true)
          : null,
      claims: jwt.claims,
      user: user,
    );
  }

  Refused _refuse(Issues issues) => .new(issues, challenges: _invalid);

  @override
  String toString() => 'BearerJwtAuthenticator(${rules.issuer})';
}

/// The syntax of a `token68` credential (RFC 9110, section 11.2).
final _token68 = RegExp(r'^[A-Za-z0-9\-._~+/]+=*$');

/// Reads the scopes from a text with spaces, or from a list of texts.
Set<String> _scopes(Object? value) => switch (value) {
  final String text => {...text.split(' ').where((scope) => scope.isNotEmpty)},
  final List<Object?> list => {...list.whereType<String>()},
  _ => const {},
};

String? _text(Object? value) => value is String && value.isNotEmpty ? value : null;

/// The largest number of seconds from the epoch that a `DateTime` can show.
const _maxSeconds = 8640000000000;
