/// The issue of a client that is older than the minimum version of the shop.
///
/// The interceptor `MinimumVersionInterceptor` of the service gives this issue. The issue is public, so a client
/// can show a message that asks the user to upgrade.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The version of the client is older than the minimum of the shop, or the request has no version.
///
/// The client must upgrade before it can use the shop again. The status is `400`. The status `426` is not
/// correct here, because RFC 9110 uses it only for a change of protocol, with an `Upgrade` header.
final class ClientUpgradeRequired extends DomainIssue {
  /// Makes the kind for the [minimum] version. The [version] is the version that the request gave, or `null`.
  const ClientUpgradeRequired(this.minimum, {this.version});

  /// The public description of this kind.
  static const info = IssueInfo<ClientUpgradeRequired>('shop.client_upgrade_required', status: 400);

  /// The oldest version of the client that the shop accepts.
  final int minimum;

  /// The version that the request gave, or `null` if the request gave no version or a value that is not a number.
  final int? version;

  @override
  IssueInfo<ClientUpgradeRequired> get descriptor => info;

  @override
  IssueSource get defaultSource => IssueSource.header;

  @override
  Map<String, Object?> get params => {'minimum': minimum, 'version': ?version};
}
