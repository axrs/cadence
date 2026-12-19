/// The authenticator that trusts the claims of an API Gateway authorizer.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// Finds the caller from the claims that an API Gateway authorizer verified.
///
/// A JWT authorizer or a Cognito authorizer of API Gateway verifies the token before Lambda gets the event. The
/// event formats put the claims in the principal of the request:
///
/// - API Gateway v1: `requestContext.authorizer.claims` (Cognito) or `requestContext.authorizer.jwt.claims`.
/// - API Gateway v2: `requestContext.authorizer.jwt.claims`.
/// - API Gateway v2 with a Lambda authorizer: the `context` of its answer, from `requestContext.authorizer.lambda`. Give
///   the context the same keys as the claims. If it has no `sub`, the caller is [Anonymous].
///
/// This authenticator does not verify the token again. Thus use it only on Lambda behind an authorizer. If the
/// request does not come from a Lambda event, or if it has no claims, the caller is [Anonymous]. The adapters of
/// shelf, relic and dart_frog refuse it at startup ([TrustsGateway]).
///
/// API Gateway gives each claim as a text. A list claim can be a text with spaces, or a text in the form `[a b]`.
/// The authenticator reads all of these forms, so v1 and v2 claims give the same identity.
///
/// | Identity field | From |
/// |---|---|
/// | `subject` | the `sub` claim |
/// | `issuer` | the `iss` claim, or `api-gateway` |
/// | `kind` | `machine` if the `client_id` claim is the subject (client credentials), else `user` |
/// | `scopes` | the [scopesClaim], and the values of the [groupsClaim] |
/// | `tenant` | the [tenantClaim], if you give one |
/// | `authenticatedAt` | the `auth_time` claim, in seconds |
/// | `claims` | all the claims |
/// | `user` | [resolveUser], if you give one |
final class GatewayClaimsAuthenticator<D> implements Authenticator<D>, TrustsGateway {
  /// Makes the authenticator.
  const GatewayClaimsAuthenticator({
    this.resolveUser,
    this.scopesClaim = 'scope',
    this.groupsClaim = 'cognito:groups',
    this.tenantClaim,
  });

  /// Finds the user of the app for the subject, or `null` if the app needs no user.
  ///
  /// If the result is `Pass(null)`, the caller gets `403` with `IdentityUnresolvable`.
  final ResolveUser<D>? resolveUser;

  /// The claim with the scopes, for example `scope` or `scp`.
  final String scopesClaim;

  /// A claim with more scopes, for example the groups of a Cognito user, or `null`.
  final String? groupsClaim;

  /// The claim with the tenant of the caller, or `null` if the app has no tenants.
  final String? tenantClaim;

  /// The issuer of an identity if the claims have no `iss`.
  static const defaultIssuer = 'api-gateway';

  @override
  Future<AuthOutcome> authenticate(RawRequest request, D deps) async {
    final principal = request.principal;
    if (principal == null || !request.meta.source.startsWith('lambda:')) return const Anonymous();
    final claims = principal.claims;
    final subject = principal.subject ?? _text(claims['sub']);
    if (subject == null) return const Anonymous();
    if (resolveUser case final resolve?) {
      return switch (await resolve(subject, deps)) {
        Fail(:final issues) => Refused(issues),
        Pass(value: null) => Refused(Issues.single(const IdentityUnresolvable())),
        Pass(:final value) => Authenticated(_identityOf(claims, subject, user: value)),
      };
    }
    return Authenticated(_identityOf(claims, subject, user: null));
  }

  /// Gives the identity of the [subject] with the [claims] of the gateway, and its [user].
  Identity _identityOf(Map<String, Object?> claims, String subject, {required Object? user}) => Identity(
    subject: subject,
    issuer: _text(claims['iss']) ?? defaultIssuer,
    kind: _text(claims['client_id']) == subject ? .machine : .user,
    scopes: {
      ...claimValues(claims[scopesClaim]),
      if (groupsClaim case final groups?) ...claimValues(claims[groups]),
    },
    tenant: tenantClaim == null ? null : _text(claims[tenantClaim]),
    authenticatedAt: _authTimeOf(claims['auth_time']),
    claims: claims,
    user: user,
  );

  /// Gives the time of the `auth_time` claim [value], in seconds as a number or a text.
  ///
  /// A time out of the range of a `DateTime` gives no time, so the authenticator does not throw.
  static DateTime? _authTimeOf(Object? value) {
    final seconds = switch (value) {
      final int seconds when seconds.abs() <= _maxEpochSeconds => seconds,
      final String text => switch (int.tryParse(text)) {
        final int seconds when seconds.abs() <= _maxEpochSeconds => seconds,
        _ => null,
      },
      _ => null,
    };
    return seconds == null ? null : DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
  }

  @override
  String toString() => 'GatewayClaimsAuthenticator';
}

/// Reads the values of a list claim of API Gateway.
///
/// The claim can be a list, a text with spaces or commas, or a text in the form `[a b]`. For example, an HTTP API
/// gives the list `["admin", "staff"]` as the text `[admin staff]`.
Set<String> claimValues(Object? value) => switch (value) {
  final List<Object?> list => {...list.whereType<String>().where((item) => item.isNotEmpty)},
  final String text => {
    ...(text.startsWith('[') && text.endsWith(']') ? text.substring(1, text.length - 1) : text)
        .split(RegExp(r'[\s,]+'))
        .where((item) => item.isNotEmpty),
  },
  _ => const {},
};

String? _text(Object? value) => value is String && value.isNotEmpty ? value : null;

/// The largest number of seconds from the epoch that a `DateTime` can hold.
const _maxEpochSeconds = 8640000000000;
