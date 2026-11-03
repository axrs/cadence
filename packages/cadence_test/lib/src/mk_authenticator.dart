/// The authenticator for a test.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:matcher/matcher.dart';

import 'mk_queue.dart';

/// An authenticator for a test. It does not read the credential of the request.
///
/// Each request gets the outcome of the constructor:
///
/// - [MkAuthenticator.anonymous]: the caller is `Anonymous`.
/// - [MkAuthenticator.as]: the caller is `Authenticated`, with a user of the app.
/// - [MkAuthenticator.refusing]: the authenticator gives `Refused`.
///
/// Give a different outcome to some requests with [next]. The [mk] queue records each request.
///
/// ```dart
/// final auth = MkAuthenticator<ShopDeps>.as(staff);
/// auth.next(MkReply.value(const Anonymous()), condition: isA<RawRequest>());
/// ```
final class MkAuthenticator<D> implements Authenticator<D> {
  MkAuthenticator._(AuthOutcome outcome) : mk = MkQueue(name: 'authenticator', otherwise: MkReply.value(outcome));

  /// Makes an authenticator that makes each caller `Anonymous`.
  factory MkAuthenticator.anonymous() => MkAuthenticator._(const Anonymous());

  /// Makes an authenticator that makes each caller `Authenticated`, with the [user] in the `Identity`.
  ///
  /// The default [subject] is the `id` of the [user], if it has one. Else it is `user.toString()`. The `Identity`
  /// has the [scopes] and the [kind], and its issuer is `mk`.
  factory MkAuthenticator.as(
    Object user, {
    String? subject,
    Set<String> scopes = const {},
    CredentialKind kind = .user,
  }) => MkAuthenticator._(
    Authenticated(Identity(subject: subject ?? _subjectOf(user), issuer: 'mk', kind: kind, scopes: scopes, user: user)),
  );

  /// Makes an authenticator that refuses each credential with one issue of the [kind].
  ///
  /// The default [kind] is `AuthenticationInvalid`, so the response is `401`.
  factory MkAuthenticator.refusing([IssueKind kind = const AuthenticationInvalid('mk')]) =>
      MkAuthenticator._(Refused(Issues.single(kind)));

  /// The queue of the outcomes. It records each request that the authenticator got.
  final MkQueue<RawRequest, AuthOutcome> mk;

  /// Gives [reply] to the next request that matches [condition], [count] times.
  ///
  /// The other requests get the outcome of the constructor. The rules are the same as for `MkQueue.next`.
  void next(MkReply<AuthOutcome> reply, {Matcher? condition, int? count = 1}) =>
      mk.next(reply, condition: condition, count: count);

  @override
  Future<AuthOutcome> authenticate(RawRequest request, D dependencies) => mk.reply(request);

  /// The `id` of [user], or `user.toString()` if the user has no `id`.
  static String _subjectOf(Object user) {
    try {
      // The check is structural, so each user type with an `id` agrees. The `try` catches a missing member.
      // ignore: avoid-dynamic
      final dynamic value = user;
      // ignore: avoid_dynamic_calls
      return '${value.id}';
    } on NoSuchMethodError {
      return '$user';
    }
  }

  @override
  String toString() => 'MkAuthenticator(${mk.otherwise ?? 'no answer'})';
}
