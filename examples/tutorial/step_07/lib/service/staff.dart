/// The staff of the shop, and the authenticator of the local server.
///
/// The authenticator puts a [StaffUser] in the identity of a request. A handler reads it with
/// `ctx.userAs<StaffUser>()`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'app.dart';

// #docregion user
/// The role of a member of the staff.
enum StaffRole {
  /// Can create and change products.
  editor,

  /// Can also delete products.
  admin,
}

/// A member of the staff. The app keeps it in `Identity.user`.
final class StaffUser {
  /// Makes the user [id] with the [role].
  const StaffUser(this.id, this.role);

  /// The id, for example `usr_editor`. It is also the subject of the identity.
  final String id;

  /// The role.
  final StaffRole role;
}
// #enddocregion user

// #docregion authenticator
/// Finds the staff user of a bearer token in a fixed table.
///
/// A request with no `Authorization` header is anonymous. A token that is not in the table gives `401`. Each staff
/// user gets the scope `products:write`.
///
/// Warning: Do not use this authenticator in production. The tokens are fixed texts. Use it only on a local machine
/// and in tests.
final class StaffAuthenticator implements Authenticator<ShopDeps> {
  /// Makes the authenticator.
  const StaffAuthenticator();

  /// The staff user of each token.
  static const tokens = {
    'local-editor': StaffUser('usr_editor', StaffRole.editor),
    'local-admin': StaffUser('usr_admin', StaffRole.admin),
  };

  @override
  Future<AuthOutcome> authenticate(RawRequest request, ShopDeps dependencies) async {
    final header = request.header('authorization');
    if (header == null) return const Anonymous();
    final user = header.startsWith('Bearer ') ? tokens[header.substring(7)] : null;
    if (user == null) return Refused(Issues.single(const AuthenticationInvalid('the token is not known')));
    return Authenticated(
      Identity(
        subject: user.id,
        issuer: 'shop-local',
        kind: CredentialKind.user,
        scopes: const {'products:write'},
        user: user,
      ),
    );
  }
}

/// Gives the authenticator of `cadence dev`. The function does not use the [root].
Authenticator<ShopDeps> devAuthenticator(ShopDeps root) => const StaffAuthenticator();
// #enddocregion authenticator
