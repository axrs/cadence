import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// The `cadence.yaml` of the example shop.
const shop = '''
app: package:shop_service/build_shop_app.dart#buildShopApp
roots:
  tooling: package:shop_service/roots.dart#toolingRoot
  dev: package:shop_service/roots.dart#devRoot
auth:
  dev: package:shop_service/roots.dart#devAuthenticator
  local: package:shop_service/roots.dart#localAuthenticator
''';

/// The directory of the example shop, from the directory of this package.
final shopDirectory = Directory('../../examples/shop/shop_service');

/// An [AppRunner] that gives the [result], and keeps the name and the source of each run.
///
/// [serve] gives the [exitCode].
final class FakeAppRunner implements AppRunner {
  FakeAppRunner(this.result, {this.exitCode = 0});

  final Checked<Map<String, Object?>> result;
  final int exitCode;
  final runs = <(String, String)>[];

  @override
  Future<int> serve(String name, String source, Directory directory) async {
    runs.add((name, source));
    return exitCode;
  }

  @override
  Future<Checked<Map<String, Object?>>> run(String name, String source, Directory directory) async {
    runs.add((name, source));
    return result;
  }
}
