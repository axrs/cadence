/// The configuration of a service for the command line: `cadence.yaml`.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:yaml/yaml.dart';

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

  static const _keys = ['app', 'roots', 'auth', 'environments', 'lambda', 'indexes', 'namespace', 'config'];
  static const _auth = ['dev', 'local'];
  static const _roots = ['tooling', 'dev'];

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

  /// Reads `cadence.yaml` in [directory]. The default is the current directory.
  ///
  /// If the file does not exist, gives `Fail` with `Required` at the root. If the file cannot be read, gives
  /// `Fail` with `Unavailable`. Else gives the result of [parse]. This method does not throw.
  static Future<Checked<CadenceConfig>> load({Directory? directory}) async {
    final file = File('${(directory ?? .current).path}${Platform.pathSeparator}$fileName');
    final String text;
    try {
      if (!await file.exists()) {
        return Fail(
          Issues.of(
            Issue(
              const Required(),
              hint: Because('There is no $fileName in ${file.parent.path}. Run the command at the root of a service.'),
            ),
          ),
        );
      }
      text = await file.readAsString();
    } on Object catch (error) {
      return Fail(Issues.of(Issue(const Unavailable(), hint: Because('The file $fileName cannot be read ($error).'))));
    }
    return parse(text);
  }

  /// Reads the configuration from the YAML [text].
  ///
  /// The result lists every problem, each at its path, for example `/roots/tooling`. The problems are a YAML
  /// syntax error, a missing `app` or `roots.tooling`, a wrong type, a wrong function reference, and an unknown key.
  /// This method does not throw.
  static Checked<CadenceConfig> parse(String text) => _load(text).andThen(_read);

  /// Gives the YAML document of the [text], if it is a map.
  static Checked<Map<Object?, Object?>> _load(String text) {
    final Object? document;
    try {
      document = loadYaml(text);
    } on YamlException catch (error) {
      return Fail(
        Issues.of(Issue(Malformed('yaml', offset: error.span?.start.offset), hint: Because(error.message))),
      );
    }
    if (document is Map<Object?, Object?>) return Pass(document);
    return Fail(Issues.of(Issue(TypeMismatch(expected: .object, received: _typeOf(document)))));
  }

  /// Reads each setting of the [document], and collects every issue.
  static Checked<CadenceConfig> _read(Map<Object?, Object?> document) {
    final reader = _Reader();
    final refs = _refsOf(reader, document);
    final rest = _restOf(reader, document);
    return reader.finish(
      () => CadenceConfig(
        app: refs.app!,
        tooling: refs.tooling!,
        dev: refs.dev,
        devAuth: refs.devAuth,
        localAuth: refs.localAuth,
        environments: rest.environments,
        lambdaFunctions: rest.lambdaFunctions,
        indexes: rest.indexes,
        namespace: rest.namespace,
        config: rest.config,
      ),
    );
  }

  /// Reads the environments, the Lambda functions, the indexes, the namespace and the `config` function.
  static _Rest _restOf(_Reader reader, Map<Object?, Object?> document) => (
    environments: reader.environments(document['environments']),
    lambdaFunctions: _functions(document['lambda'], reader.issues),
    indexes: reader.indexes(document['indexes']),
    namespace: reader.namespace(document['namespace']),
    config: reader.ref(IssuePath.root / 'config', document['config'], required: false),
  );

  /// Checks the keys of the [document], and reads the functions of `app`, `roots` and `auth`.
  static _Refs _refsOf(_Reader reader, Map<Object?, Object?> document) {
    reader.unknownKeys(document, _keys, IssuePath.root);
    final app = reader.ref(IssuePath.root / 'app', document['app'], required: true);
    final (tooling, dev) = reader.roots(document['roots']);
    final (devAuth, localAuth) = reader.auth(document['auth']);
    return (app: app, tooling: tooling, dev: dev, devAuth: devAuth, localAuth: localAuth);
  }

  /// Reads `lambda: {functions: {<name>: [<endpoint>, …] or '*'}}`, and adds an issue for each problem.
  static Map<String, List<String>> _functions(Object? lambda, List<Issue> issues) {
    final at = IssuePath.root / 'lambda';
    final section = _objectAt(issues, at, lambda);
    if (section == null) return const {};
    for (final key in section.keys) {
      if (key != 'functions') issues.add(Issue(UnknownField('$key'), at: at / '$key', atKey: true));
    }
    final found = _objectAt(issues, at / 'functions', section['functions']);
    if (found == null) return const {};
    final functions = {
      for (final entry in found.entries) '${entry.key}': ?_function(issues, at / 'functions', entry),
    };
    _checkOneRest(issues, at / 'functions', functions);
    return functions;
  }

  /// Gives the [value] at [at] if it is an object.
  ///
  /// If the value is `null`, gives `null`. If the value is not an object, adds a `TypeMismatch` and gives `null`.
  static Map<Object?, Object?>? _objectAt(List<Issue> issues, IssuePath at, Object? value) {
    if (value == null || value is Map<Object?, Object?>) return value as Map<Object?, Object?>?;
    issues.add(
      Issue(
        TypeMismatch(expected: .object, received: _typeOf(value)),
        at: at,
      ),
    );
    return null;
  }

  /// Reads the function of the [entry] under [at]: a list of endpoint names, or `'*'` for each other route.
  ///
  /// Adds an issue for a name of a function that is not valid, and for a value that is not valid. If the value is not
  /// valid, gives `null`.
  static List<String>? _function(List<Issue> issues, IssuePath at, MapEntry<Object?, Object?> entry) {
    final named = at / '${entry.key}';
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9_-]{0,63}$').hasMatch('${entry.key}')) {
      issues.add(Issue(const InvalidFormat(Format.pattern('function name')), at: named, atKey: true));
    }
    switch (entry.value) {
      case '*':
        return const ['*'];
      case final List<Object?> names when names.isNotEmpty && names.every((name) => name is String && name != '*'):
        return [for (final name in names) name! as String];
      default:
        issues.add(
          Issue(
            const TypeMismatch(expected: .array, received: .object),
            at: named,
            hint: const Because("Give a list of endpoint names, or '*' for each other route."),
          ),
        );
        return null;
    }
  }

  /// Adds an issue if more than one of the [functions] is `'*'`. A list of endpoint names does not contain `'*'`.
  static void _checkOneRest(List<Issue> issues, IssuePath at, Map<String, List<String>> functions) {
    final rest = [
      for (final MapEntry(:key, :value) in functions.entries)
        if (value case ['*']) key,
    ];
    if (rest.length <= 1) return;
    issues.add(
      Issue(
        Inconsistent(rest, 'one_rest_function'),
        at: at,
        hint: const Because("Only one function can be '*'."),
      ),
    );
  }

  /// Adds a `TypeMismatch` for a setting that is not a text, and gives no entry.
  static Map<String, String> _wrong(List<Issue> issues, IssuePath at, Object? value) {
    issues.add(
      Issue(
        TypeMismatch(expected: .string, received: _typeOf(value)),
        at: at,
      ),
    );
    return const {};
  }

  static DataType _typeOf(Object? value) => switch (value) {
    null => .nullValue,
    String() => .string,
    int() => .integer,
    num() => .number,
    bool() => .boolean,
    Map() => .object,
    _ => .array,
  };

  @override
  String toString() => 'CadenceConfig($app, tooling: $tooling${dev == null ? '' : ', dev: $dev'})';
}
