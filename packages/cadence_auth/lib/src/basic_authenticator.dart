/// An authenticator for HTTP Basic credentials (RFC 7617).
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'any_of.dart';
import 'passwords.dart';

/// The record of a user name and its password hash in a store. It does not contain the password.
final class StoredPassword {
  /// Makes the record.
  const StoredPassword({required this.username, required this.passwordHash, this.scopes = const {}});

  /// The user name.
  final String username;

  /// The hash of the password, from [PasswordHasher.hash].
  final String passwordHash;

  /// The scopes of the user.
  final Set<String> scopes;

  /// Shows the user name. It does not show the hash.
  @override
  String toString() => 'StoredPassword($username)';
}

/// Finds the stored password of the [username], or `Pass(null)` if there is no such user.
typedef PasswordLookup<D> = Future<Checked<StoredPassword?>> Function(D dependencies, String username);

/// Authenticates a caller with `Authorization: Basic <base64(user:password)>`.
///
/// Use it only over HTTPS, because the password is in each request. Each verification takes the time of one
/// password hash. Thus, use a rate limit on the endpoints.
///
/// The identity has the subject `basic:<username>`, the kind `CredentialKind.user` and the stored scopes. An unknown
/// user and a wrong password give the same `401` and take the same time. Only the trace shows the reason.
final class BasicAuthenticator<D> implements RecognisingAuthenticator<D> {
  /// Makes the authenticator.
  BasicAuthenticator({
    required this.lookup,
    this.realm = 'cadence',
    this.hasher = const PasswordHasher(),
    this.issuer = 'basic',
  });

  /// The largest length of the credential, in characters. A longer credential is malformed.
  static const maxLength = 1024;

  /// Finds the stored password.
  final PasswordLookup<D> lookup;

  /// The `realm` of the challenge.
  final String realm;

  /// Verifies the passwords.
  final PasswordHasher hasher;

  /// The value of `Identity.issuer`.
  final String issuer;

  /// A hash that the authenticator verifies for an unknown user. Thus an unknown user takes the same time.
  late final String _absent = hasher.hash('absent');

  @override
  List<String> get challenges => ['Basic realm="$realm", charset="UTF-8"'];

  @override
  bool recognises(RawRequest request) =>
      request.headers.values('authorization').any((value) => _scheme.hasMatch(value));

  @override
  Future<AuthOutcome> authenticate(RawRequest request, D dependencies) async {
    final values = request.headers.values('authorization');
    final basic = [
      for (final value in values)
        if (_scheme.firstMatch(value) case final match?) match.group(1) ?? '',
    ];
    if (basic.isEmpty) return Anonymous(challenges: challenges);
    final credentials = values.length == 1 ? _decode(basic.single) : null;
    if (credentials == null) return _refuse('malformed');
    final (username, password) = credentials;

    final StoredPassword? stored;
    switch (await lookup(dependencies, username)) {
      case Fail(:final issues):
        return Refused(issues);
      case Pass(:final value):
        stored = value;
    }
    final matches = hasher.verify(password, stored?.passwordHash ?? _absent);
    if (stored == null) return _refuse('unknown_user');
    if (!matches) return _refuse('password');
    return Authenticated(
      Identity(subject: 'basic:${stored.username}', issuer: issuer, kind: CredentialKind.user, scopes: stored.scopes),
    );
  }

  Refused _refuse(String reason) => Refused(Issues.single(AuthenticationInvalid(reason)), challenges: challenges);

  /// Decodes `user:password` from base64 and UTF-8 (RFC 7617, section 2). Gives `null` if the credential is not
  /// correct.
  static (String, String)? _decode(String credential) {
    if (credential.isEmpty || credential.length > maxLength || !_base64.hasMatch(credential)) return null;
    try {
      final text = utf8.decode(base64.decode(credential));
      final colon = text.indexOf(':');
      if (colon < 1) return null;
      return (text.substring(0, colon), text.substring(colon + 1));
    } on FormatException {
      return null;
    }
  }

  @override
  String toString() => 'BasicAuthenticator($realm)';
}

/// The `Basic` scheme and its credential. The name of the scheme ignores the case.
final _scheme = RegExp(r'^\s*basic(?:\s+(.*?))?\s*$', caseSensitive: false);

/// The syntax of base64 with padding.
final _base64 = RegExp(r'^[A-Za-z0-9+/]+={0,2}$');
