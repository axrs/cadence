/// The catalog staff of the shop, their roles, and the authenticator of the local server.
///
/// `StaffAuthenticator` puts a `StaffUser` in the identity of a request. A handler reads it with
/// `ctx.userAs<StaffUser>()`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'refunds/membership.dart';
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
  .viewer => {CatalogPermission.productsRead},
  .editor => {CatalogPermission.productsRead, CatalogPermission.productsCreate},
  .publisher || .admin => CatalogPermission.values.toSet(),
};

/// A member of the staff. The app keeps this type in `Identity.user`, and a handler reads it with `ctx.userAs`.
final class StaffUser {
  /// Makes the user [id] with the [catalogRole] and the [memberships] of shops.
  ///
  /// A user with no catalog role is not catalog staff. The authenticator loads the memberships with the identity,
  /// one time for each request.
  const StaffUser(this.id, {this.catalogRole, this.memberships = const {}});

  /// The id, for example `usr_1`. It is also the subject of the identity.
  final String id;

  /// The catalog role, or `null`.
  final CatalogRole? catalogRole;

  /// The memberships of this user, by the id of the shop.
  final Map<String, Membership> memberships;

  /// Gives the membership in the shop [shopId].
  ///
  /// If the user is not a member, gives `Fail` with `NotFound` for the shop. Thus the response is `404`, and a
  /// user who is not a member does not learn that the shop exists.
  Checked<Membership> membershipIn(String shopId) => switch (memberships[shopId]) {
    final membership? => Pass(membership),
    null => Fail(Issues.single(NotFound('shop', shopId))),
  };

  /// Whether the role of this user permits the [permission].
  bool can(CatalogPermission permission) =>
      catalogRole != null && catalogPermissionsOf(catalogRole!).contains(permission);

  @override
  String toString() => 'StaffUser($id, ${catalogRole?.name ?? 'no catalog role'})';
}

/// Finds the staff user of a bearer token in a fixed table.
///
/// A request with no `Authorization` header is anonymous. A token that is not in the table gives `401`. A member of
/// the catalog staff gets the scope `products:write`. A member of a shop gets the scope `refunds:write`.
///
/// Warning: Do not use this authenticator in production. The tokens are fixed texts. Use it only on a local machine.
final class StaffAuthenticator implements Authenticator<ShopDeps> {
  /// Makes the authenticator with the staff user of each token in [tokens].
  const StaffAuthenticator(this.tokens);

  /// The authenticator of the local server, with one token for each catalog role, for example `local-editor`.
  StaffAuthenticator.local() : tokens = localStaffTokens;

  /// The tokens of the local server:
  ///
  /// - `local-<role>` for each catalog role, for example `local-editor`.
  /// - `local-agent`, `local-supervisor` and `local-owner`: support staff of the shop `shp_1`.
  /// - `local-customer`: a support agent of `shp_1` who also placed the order `ord_2`.
  static final localStaffTokens = {
    for (final role in CatalogRole.values) 'local-${role.name}': StaffUser('usr_${role.name}', catalogRole: role),
    for (final (name, role) in [
      ('agent', ShopRole.supportAgent),
      ('supervisor', ShopRole.supportSupervisor),
      ('owner', ShopRole.owner),
      ('customer', ShopRole.supportAgent),
    ])
      'local-$name': StaffUser(
        'usr_$name',
        memberships: {
          'shp_1': Membership(shopId: 'shp_1', role: role),
          'shp_2': Membership(shopId: 'shp_2', role: role),
        },
      ),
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
        kind: .user,
        scopes: {
          if (user.catalogRole != null) 'products:write',
          if (user.memberships.isNotEmpty) 'refunds:write',
          // A catalog admin can read the metrics and the info of the admin routes.
          if (user.catalogRole == .admin) 'cadence:admin',
        },
        user: user,
      ),
    );
  }
}
