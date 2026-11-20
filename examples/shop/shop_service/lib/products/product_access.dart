/// The permissions that a caller needs to change a product.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '../staff.dart';
import 'product.dart';

/// Checks that the role of the caller permits a change of the [product] to the status [next].
///
/// The role must permit `products.create`. If the [product] or the status [next] is not a draft, the role must also
/// permit `products.publish`. Else the result is `Fail` with `Forbidden`, and the response is `403`. The issue of
/// the new status is at [statusAt], if the request gives the status.
Checked<void> ensureCanChange(
  Product product,
  RequestContext ctx, {
  ProductStatus? next,
  IssuePath? statusAt,
}) {
  final StaffUser staff;
  switch (ctx.userAs<StaffUser>()) {
    case Fail(:final issues):
      return Fail(issues);
    case Pass(:final value):
      staff = value;
  }
  final public = product.status != .draft || (next ?? product.status) != .draft;
  final issues = [
    if (!staff.can(.productsCreate)) Issue(const Forbidden(permission: 'products.create')),
    if (public && !staff.can(.productsPublish))
      switch (statusAt) {
        // Only the new status makes the change public. The caller can give the status "draft" in its place.
        final at? when product.status == .draft => Issue(
          const Forbidden(permission: 'products.publish'),
          at: at,
          hint: const Expected('the status "draft"'),
        ),
        _ => Issue(const Forbidden(permission: 'products.publish')),
      },
  ];
  return switch (Issues.tryOf(issues)) {
    final found? => Fail(found),
    null => Checked.ok,
  };
}

/// Checks that the role of the caller permits `products.publish`. Else the result is `Fail` with `Forbidden`.
Checked<void> ensureCanPublish(RequestContext ctx) => switch (ctx.userAs<StaffUser>()) {
  Fail(:final issues) => Fail(issues),
  Pass(:final value) when value.can(.productsPublish) => Checked.ok,
  Pass() => Fail(Issues.single(const Forbidden(permission: 'products.publish'))),
};
