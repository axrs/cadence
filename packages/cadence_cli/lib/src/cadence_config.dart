/// The configuration of a service for the command line: `cadence.yaml`.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:yaml/yaml.dart';

part 'cadence_config_parser.dart';
part 'config_reader.dart';
part 'function_ref.dart';

/// The configuration in `cadence.yaml`.
///
/// ```yaml
/// app: package:shop_service/app.dart#buildShopApp
/// roots:
///   tooling: package:shop_service/roots.dart#toolingRoot   # no I/O: for check, routes and openapi
///   dev: package:shop_service/roots.dart#devRoot           # local stores: for dev
/// auth:
///   dev: package:shop_service/roots.dart#devAuthenticator  # the authenticator of dev
///   local: package:shop_service/roots.dart#localAuthenticator  # the authenticator of dev --auth local
/// environments:
///   staging: { traces: s3://shop-traces/staging, region: ap-southeast-2 }
/// lambda:
///   functions:                                             # the Lambda layout of cadence infra export
///     public: [GetProduct, ListProducts]
///     api: '*'                                             # each other route
/// ```
final class CadenceConfig {
  /// Makes the configuration.
  const CadenceConfig({
    required this.app,
    required this.tooling,
    this.dev,
    this.devAuth,
    this.localAuth,
    this.environments = const {},
    this.lambdaFunctions = const {},
    this.indexes = const {},
    this.namespace,
    this.config,
  });

  /// The name of the file.
  static const fileName = 'cadence.yaml';

  /// The function that builds the app from a root. Every runtime uses the same function.
  final FunctionRef app;

  /// The function that makes the root of the tooling commands. It must do no I/O.
  final FunctionRef tooling;

  /// The function that makes the root of `cadence dev`, or `null`.
  final FunctionRef? dev;

  /// The function that gives the authenticator of `cadence dev` from the dev root, or `null`.
  ///
  /// If it is `null`, `cadence dev` makes each caller anonymous.
  final FunctionRef? devAuth;

  /// The function that gives the authenticator of `cadence dev --auth local`, or `null`.
  ///
  /// The function gets the dev root and the `LocalIssuer`.
  final FunctionRef? localAuth;

  /// The settings of each environment, by its name. Each setting is a text.
  final Map<String, Map<String, String>> environments;

  /// The Lambda layout of `lambda.functions`: the endpoint names of each function, by the name of the
  /// function. The list `['*']` means each route that no other function has.
  ///
  /// If it is empty, one function serves each route.
  final Map<String, List<String>> lambdaFunctions;

  /// The tables and the columns of the sorts of `cadence routes --indexes --sql`, by the endpoint name.
  ///
  /// ```yaml
  /// indexes:
  ///   ListProducts: { table: products, columns: { updatedAt: updated_at, id: product_id } }
  /// ```
  ///
  /// A sort field with no column uses its name in snake case, for example `createdAt` gives `created_at`.
  final Map<String, IndexTable> indexes;

  /// The namespace of the app, or `null` if the file does not give it.
  ///
  /// The app gives its namespace in `App.build(namespace:)`, so a new project does not write this key. If the file
  /// gives the key, `cadence check` fails if the two values differ. The commands that do not build the app read the
  /// namespace with `namespaceOf`.
  final String? namespace;

  /// The `ConfigContract` of the app for `cadence config`, or `null`.
  ///
  /// The reference can name a value, a getter or a function with no arguments, for example
  /// `package:shop_service/shop_config.dart#ShopConfig.contract`.
  final FunctionRef? config;

  @override
  String toString() => 'CadenceConfig($app, tooling: $tooling${dev == null ? '' : ', dev: $dev'})';
}
