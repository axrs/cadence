/// The catalog staff of the shop, their roles, and the authenticator of the local server.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'shop_deps.dart';

/// The role of a member of the catalog staff.
enum CatalogRole {
  /// Can read the products.
  viewer,

  /// Can also make draft products.
  editor,

  /// Can also publish products.
  publisher,

  /// Can do all the operations of the catalog.
  admin,
}

/// An operation on the catalog that a role permits.
enum CatalogPermission {
  /// Read the products.
  productsRead,

  /// Make a product.
  productsCreate,

  /// Make or change a product that is published.
  productsPublish,
}

/// Gives the permissions of the [role].
Set<CatalogPermission> catalogPermissionsOf(CatalogRole role) => switch (role) {
  CatalogRole.viewer => {CatalogPermission.productsRead},
  CatalogRole.editor => {CatalogPermission.productsRead, CatalogPermission.productsCreate},
  CatalogRole.publisher || CatalogRole.admin => CatalogPermission.values.toSet(),
};

/// A member of the staff. The app keeps this type in `Identity.user`, and a handler reads it with `ctx.userAs`.
final class StaffUser {
  /// Makes the user [id] with the [catalogRole]. A user with no catalog role is not catalog staff.
  const StaffUser(this.id, {this.catalogRole});

  /// The id, for example `usr_1`. It is also the subject of the identity.
  final String id;

  /// The catalog role, or `null`.
  final CatalogRole? catalogRole;

  /// Whether the role of this user permits the [permission].
  bool can(CatalogPermission permission) =>
      catalogRole != null && catalogPermissionsOf(catalogRole!).contains(permission);

  @override
  String toString() => 'StaffUser($id, ${catalogRole?.name ?? 'no catalog role'})';
}

/// Finds the staff user of a bearer token in a fixed table.
///
/// A request with no `Authorization` header is anonymous. A token that is not in the table gives `401`. A member of
/// the catalog staff gets the scope `products:write`.
///
/// Warning: Do not use this authenticator in production. The tokens are fixed texts. Use it only on a local machine.
final class StaffAuthenticator implements Authenticator<ShopDeps> {
  /// Makes the authenticator with the staff user of each token in [tokens].
  const StaffAuthenticator(this.tokens);

  /// The authenticator of the local server, with one token for each catalog role, for example `local-editor`.
  StaffAuthenticator.local()
    : tokens = {
        for (final role in CatalogRole.values) 'local-${role.name}': StaffUser('usr_${role.name}', catalogRole: role),
      };

  /// The staff user of each token.
  final Map<String, StaffUser> tokens;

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
        scopes: {if (user.catalogRole != null) 'products:write'},
        user: user,
      ),
    );
  }
}
