/// The roots that `cadence.yaml` names for the `cadence` command.
///
/// A root is the value that the app starts from. The `cadence` command calls these functions, and then calls
/// `buildShopApp` with the result. The server calls `localRoot`, `postgresRoot` or `sqliteRoot` directly.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'events/event_bus.dart';
import 'memory_database.dart';
import 'shop_config.dart';
import 'shop_deps.dart';
import 'shop_root.dart';
import 'staff.dart';

/// Makes the root of the tooling commands, for example `cadence check`.
///
/// The root has an empty database in memory, and a bus of the events that drops each line. The function does no
/// I/O. The tooling commands build the app with it, and do not serve requests.
ShopRoot toolingRoot() => ShopRoot(
  database: MemoryDatabase(),
  events: LogEventBus(write: _drop),
);

/// Makes the root of `cadence dev`. The root writes each published event to the standard output.
///
/// The root comes from `ShopConfig.openRoot`, with the configuration of the environment: `DATABASE_URL`,
/// `DATABASE_PATH` and `SHOP_MINIMUM_CLIENT_VERSION`. If a variable is bad, gives a `Fail` with each issue of the
/// configuration.
Future<Checked<ShopRoot>> devRoot() async => switch (ShopConfig.fromEnvironment()) {
  Pass(value: final config) => config.openRoot(),
  Fail(:final issues) => Fail(issues),
};

/// Gives the authenticator of `cadence dev`: the local staff, with one token for each catalog role.
///
/// For example, send `Authorization: Bearer local-publisher`. The function does not use the [root].
Authenticator<ShopDeps> devAuthenticator(ShopRoot root) => StaffAuthenticator.local();

/// Gives the authenticator of `cadence dev --auth local`: a `BearerJwtAuthenticator` for the tokens of the [issuer].
///
/// The real verification code checks each token. The subject `usr_<role>` is the staff user with the catalog role,
/// for example `usr_publisher`. A token for another subject gives `403`. Get a token with
/// `cadence token --sub usr_publisher --scope products:write`. The function does not use the [root].
Authenticator<ShopDeps> localAuthenticator(ShopRoot root, LocalIssuer issuer) => BearerJwtAuthenticator<ShopDeps>(
  rules: issuer.rules,
  jwks: JwksCache(issuer.jwksUri, fetch: issuer.fetch),
  resolveUser: (subject, dependencies) async => Pass(_localStaff[subject]),
);

/// The staff user of each subject of a local token: `usr_<role>` for each `CatalogRole`.
final _localStaff = {
  for (final role in CatalogRole.values) 'usr_${role.name}': StaffUser('usr_${role.name}', catalogRole: role),
};

/// Drops a line of the event bus. It is the default `log`.
void _drop(String line) {}
