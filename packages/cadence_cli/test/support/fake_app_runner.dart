import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/app_runner.dart';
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
/// [serve] keeps the environment of the runner in [environments], calls [onServe], and gives the [exitCode].
final class FakeAppRunner implements AppRunner {
  FakeAppRunner(this.result, {this.exitCode = 0, this.onServe});

  final Checked<Map<String, Object?>> result;
  final int exitCode;
  final Future<void> Function()? onServe;
  final runs = <(String, String)>[];
  final environments = <Map<String, String>>[];

  @override
  Future<int> serve(
    Directory directory,
    String name,
    String source, {
    Map<String, String> environment = const {},
    Future<void>? stop,
  }) async {
    runs.add((name, source));
    environments.add(environment);
    await onServe?.call();
    return exitCode;
  }

  @override
  Future<Checked<Map<String, Object?>>> run(String name, String source, Directory directory) async {
    runs.add((name, source));
    return result;
  }
}
