/// The roles and the permissions of the staff of a shop.
///
/// A `StaffUser` has a membership in each of its shops. `CreateRefundHandler` reads the membership of the caller in
/// the shop of the order.
library;

/// The role of a staff member in a shop.
enum ShopRole {
  /// The owner of the shop. The owner can do all.
  owner,

  /// A manager of the shop. A manager can do all.
  manager,

  /// A supervisor of the support staff. A supervisor can approve refunds.
  supportSupervisor,

  /// A member of the support staff. An agent can ask for refunds to a limit.
  supportAgent,

  /// A staff member who can only read orders.
  viewer,
}

/// A permission in a shop. Each name is the name in `Endpoint.access`, for example `refunds.create`.
enum ShopPermission {
  /// Read the orders.
  ordersRead('orders.read'),

  /// Ask for a refund.
  refundsCreate('refunds.create'),

  /// Approve a refund that waits for an approval.
  refundsApprove('refunds.approve'),

  /// Refund an order that was paid more than 90 days ago, with no approval.
  refundsOutsideWindow('refunds.outside_window'),

  /// Refund an amount with no limit.
  refundsUnlimited('refunds.unlimited');

  /// Makes the permission with its name in `Endpoint.access`.
  const ShopPermission(this.code);

  /// The name of the permission in `Endpoint.access`.
  final String code;
}

/// Gives the permissions of the [role].
Set<ShopPermission> permissionsOf(ShopRole role) => switch (role) {
  ShopRole.owner || ShopRole.manager || ShopRole.supportSupervisor => ShopPermission.values.toSet(),
  ShopRole.supportAgent => {ShopPermission.ordersRead, ShopPermission.refundsCreate},
  ShopRole.viewer => {ShopPermission.ordersRead},
};

/// The membership of a staff member in one shop.
final class Membership {
  /// Makes the membership.
  const Membership({required this.shopId, required this.role, this.suspended = false, this.refundLimitOverride});

  /// The default refund limit, in minor units of the currency of the order: 100.00.
  static const defaultRefundLimit = 10000;

  /// The id of the shop.
  final String shopId;

  /// The role in the shop.
  final ShopRole role;

  /// Whether the shop suspended the membership. A suspended member has no permissions.
  final bool suspended;

  /// The refund limit of this member in minor units, or `null` for the [defaultRefundLimit].
  final int? refundLimitOverride;

  /// Whether the member has the [permission].
  bool can(ShopPermission permission) => !suspended && permissionsOf(role).contains(permission);

  /// The largest refund that the member can make with no approval, in minor units. `null` means no limit.
  int? get refundLimit => can(ShopPermission.refundsUnlimited) ? null : (refundLimitOverride ?? defaultRefundLimit);
}
