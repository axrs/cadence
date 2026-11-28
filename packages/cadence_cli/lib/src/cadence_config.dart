/// The configuration of a service for the command line: `cadence.yaml`.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:yaml/yaml.dart';

/// A reference to a top-level function in a library, in the form `package:shop_service/app.dart#buildShopApp`.
///
/// The name can also be a static member of a class, for example `ShopConfig.contract`.
final class FunctionRef {
  /// Makes the reference to the function [name] in the [library].
  const FunctionRef(this.library, this.name);

  /// The URI of the library, for example `package:shop_service/app.dart`.
  final Uri library;

  /// The name of the function, for example `buildShopApp`.
  final String name;

  /// The name of the package of the [library], for example `shop_service`.
  String get package => library.pathSegments.first;

  static final _pattern = RegExp(
    r'^(package:[a-z_][a-z0-9_]*/[^#\s]+\.dart)#([A-Za-z_$][A-Za-z0-9_$]*(?:\.[A-Za-z_$][A-Za-z0-9_$]*)?)$',
  );

  /// The format of a reference, for the issues.
  static const format = Format.pattern('function reference');

  /// Reads a reference from [text].
  ///
  /// If the text is not in the form `package:<package>/<path>.dart#<function>`, gives `Fail` with `InvalidFormat`.
  static Checked<FunctionRef> parse(String text, {IssuePath at = .root}) {
    final match = _pattern.firstMatch(text.trim());
    if (match == null) {
      return Fail(
        Issues.of(
          Issue(
            const InvalidFormat(format),
            at: at,
            received: Recorded(text),
            hint: const Because(
              'The value names no function. Give package:<package>/<path>.dart#<function>, for example '
              'package:shop/app.dart#buildApp.',
            ),
          ),
        ),
      );
    }
    return Pass(FunctionRef(Uri.parse(match[1]!), match[2]!));
  }

  @override
  bool operator ==(Object other) => other is FunctionRef && other.library == library && other.name == name;

  @override
  int get hashCode => Object.hash(library, name);

  @override
  String toString() => '$library#$name';
}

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
  static Checked<CadenceConfig> parse(String text) {
    final Object? document;
    try {
      document = loadYaml(text);
    } on YamlException catch (error) {
      return Fail(
        Issues.of(Issue(Malformed('yaml', offset: error.span?.start.offset), hint: Because(error.message))),
      );
    }
    final issues = <Issue>[];
    if (document is! Map) {
      return Fail(Issues.of(Issue(TypeMismatch(expected: .object, received: _typeOf(document)))));
    }
    for (final key in document.keys) {
      if (!_keys.contains(key)) issues.add(Issue(UnknownField('$key'), at: IssuePath.root / '$key', atKey: true));
    }

    FunctionRef? ref(IssuePath at, Object? value, {required bool required}) {
      switch (value) {
        case null:
          if (required) issues.add(Issue(const Required(), at: at));
          return null;
        case final String text:
          switch (FunctionRef.parse(text, at: at)) {
            case Fail(issues: final found):
              issues.addAll(found);
              return null;
            case Pass(:final value):
              return value;
          }
        default:
          issues.add(
            Issue(
              TypeMismatch(expected: .string, received: _typeOf(value)),
              at: at,
            ),
          );
          return null;
      }
    }

    final app = ref(IssuePath.root / 'app', document['app'], required: true);
    final roots = document['roots'];
    FunctionRef? tooling;
    FunctionRef? dev;
    final rootsAt = IssuePath.root / 'roots';
    if (roots == null) {
      issues.add(Issue(const Required(), at: rootsAt));
    } else if (roots is! Map) {
      issues.add(
        Issue(
          TypeMismatch(expected: .object, received: _typeOf(roots)),
          at: rootsAt,
        ),
      );
    } else {
      for (final key in roots.keys) {
        if (!_roots.contains(key)) issues.add(Issue(UnknownField('$key'), at: rootsAt / '$key', atKey: true));
      }
      tooling = ref(rootsAt / 'tooling', roots['tooling'], required: true);
      dev = ref(rootsAt / 'dev', roots['dev'], required: false);
    }

    FunctionRef? devAuth;
    FunctionRef? localAuth;
    final authAt = IssuePath.root / 'auth';
    switch (document['auth']) {
      case null:
        break;
      case final Map<Object?, Object?> auth:
        for (final key in auth.keys) {
          if (!_auth.contains(key)) {
            issues.add(Issue(UnknownField('${key ?? ''}'), at: authAt / '${key ?? ''}', atKey: true));
          }
        }
        devAuth = ref(authAt / 'dev', auth['dev'], required: false);
        localAuth = ref(authAt / 'local', auth['local'], required: false);
      case final other:
        issues.add(
          Issue(
            TypeMismatch(expected: .object, received: _typeOf(other)),
            at: authAt,
          ),
        );
    }

    final environments = <String, Map<String, String>>{};
    final environmentsAt = IssuePath.root / 'environments';
    switch (document['environments']) {
      case null:
        break;
      case final Map<Object?, Object?> found:
        for (final MapEntry(:key, :value) in found.entries) {
          final at = environmentsAt / '${key ?? ''}';
          if (value is! Map) {
            issues.add(
              Issue(
                TypeMismatch(expected: .object, received: _typeOf(value)),
                at: at,
              ),
            );
            continue;
          }
          environments['${key ?? ''}'] = {
            for (final MapEntry(key: name, value: setting) in value.entries)
              // An empty setting is `null` in YAML. Do not write it as the text `null`.
              if (setting == null || setting is Map || setting is List)
                ..._wrong(issues, at / '$name', setting)
              else
                '$name': '$setting',
          };
        }
      case final other:
        issues.add(
          Issue(
            TypeMismatch(expected: .object, received: _typeOf(other)),
            at: environmentsAt,
          ),
        );
    }

    final lambdaFunctions = _functions(document['lambda'], issues);
    final indexes = _indexes(document['indexes'], issues);
    final namespace = _namespace(issues, document['namespace']);
    final contract = ref(IssuePath.root / 'config', document['config'], required: false);

    if (Issues.tryOf(issues) case final found?) return Fail(found);
    return Pass(
      CadenceConfig(
        app: app!,
        tooling: tooling!,
        dev: dev,
        devAuth: devAuth,
        localAuth: localAuth,
        environments: environments,
        lambdaFunctions: lambdaFunctions,
        indexes: indexes,
        namespace: namespace,
        config: contract,
      ),
    );
  }

  /// Reads `namespace`, and adds an issue if it is not a lowercase name. If there is no value, gives `null`.
  static String? _namespace(List<Issue> issues, Object? value) {
    const at = IssuePath.root;
    switch (value) {
      case null:
        return null;
      case final String text when Problem.namespacePattern.hasMatch(text):
        return text;
      case String _:
        issues.add(
          Issue(
            const InvalidFormat(Format.pattern('namespace')),
            at: at / 'namespace',
            received: Recorded(value),
            hint: const Because(
              'The namespace is not correct. Use a lowercase letter, then lowercase letters, digits or _.',
            ),
          ),
        );
      default:
        issues.add(
          Issue(
            TypeMismatch(expected: .string, received: _typeOf(value)),
            at: at / 'namespace',
          ),
        );
    }
    return null;
  }

  /// Reads `indexes: {<endpoint>: {table: <name>, columns: {<field>: <column>}}}`, and adds an issue for each
  /// problem.
  static Map<String, IndexTable> _indexes(Object? found, List<Issue> issues) {
    final at = IssuePath.root / 'indexes';
    if (found == null) return const {};
    if (found is! Map) {
      issues.add(
        Issue(
          TypeMismatch(expected: .object, received: _typeOf(found)),
          at: at,
        ),
      );
      return const {};
    }
    final name = RegExp(r'^[A-Za-z_][A-Za-z0-9_.]*$');
    final tables = <String, IndexTable>{};
    for (final MapEntry(:key, :value) in found.entries) {
      final endpointAt = at / '$key';
      if (value is! Map) {
        issues.add(
          Issue(
            TypeMismatch(expected: .object, received: _typeOf(value)),
            at: endpointAt,
          ),
        );
        continue;
      }
      for (final extra in value.keys.where((field) => field != 'table' && field != 'columns')) {
        issues.add(Issue(UnknownField('$extra'), at: endpointAt / '$extra', atKey: true));
      }
      final table = value['table'];
      if (table is! String || !name.hasMatch(table)) {
        issues.add(
          Issue(
            table == null ? const Required() : const InvalidFormat(Format.pattern('SQL name')),
            at: endpointAt / 'table',
            hint: const Because('Give the name of the table, for example products or shop.products.'),
          ),
        );
      }
      final columns = <String, String>{};
      switch (value['columns']) {
        case null:
          break;
        case final Map<Object?, Object?> map:
          for (final MapEntry(key: field, value: column) in map.entries) {
            if (column is String && name.hasMatch(column) && !column.contains('.')) {
              columns['${field ?? ''}'] = column;
            } else {
              issues.add(
                Issue(const InvalidFormat(Format.pattern('SQL name')), at: endpointAt / 'columns' / '${field ?? ''}'),
              );
            }
          }
        case final other:
          issues.add(
            Issue(
              TypeMismatch(expected: .object, received: _typeOf(other)),
              at: endpointAt / 'columns',
            ),
          );
      }
      if (table is String) tables['$key'] = IndexTable(table: table, columns: columns);
    }
    return tables;
  }

  /// Reads `lambda: {functions: {<name>: [<endpoint>, …] or '*'}}`, and adds an issue for each problem.
  static Map<String, List<String>> _functions(Object? lambda, List<Issue> issues) {
    final at = IssuePath.root / 'lambda';
    if (lambda == null) return const {};
    if (lambda is! Map) {
      issues.add(
        Issue(
          TypeMismatch(expected: .object, received: _typeOf(lambda)),
          at: at,
        ),
      );
      return const {};
    }
    for (final key in lambda.keys) {
      if (key != 'functions') issues.add(Issue(UnknownField('$key'), at: at / '$key', atKey: true));
    }
    final found = lambda['functions'];
    if (found == null) return const {};
    if (found is! Map) {
      issues.add(
        Issue(
          TypeMismatch(expected: .object, received: _typeOf(found)),
          at: at / 'functions',
        ),
      );
      return const {};
    }
    final functions = <String, List<String>>{};
    final rest = <String>[];
    for (final MapEntry(:key, :value) in found.entries) {
      final named = at / 'functions' / '$key';
      if (!RegExp(r'^[A-Za-z][A-Za-z0-9_-]{0,63}$').hasMatch('$key')) {
        issues.add(Issue(const InvalidFormat(Format.pattern('function name')), at: named, atKey: true));
      }
      switch (value) {
        case '*':
          rest.add('$key');
          functions['$key'] = const ['*'];
        case final List<Object?> names when names.isNotEmpty && names.every((name) => name is String && name != '*'):
          functions['$key'] = [for (final name in names) name! as String];
        default:
          issues.add(
            Issue(
              const TypeMismatch(expected: .array, received: .object),
              at: named,
              hint: const Because("Give a list of endpoint names, or '*' for each other route."),
            ),
          );
      }
    }
    if (rest.length > 1) {
      issues.add(
        Issue(
          Inconsistent(rest, 'one_rest_function'),
          at: at / 'functions',
          hint: const Because("Only one function can be '*'."),
        ),
      );
    }
    return functions;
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

/// The table of the sorts of one endpoint, and the column of each sort field.
final class IndexTable {
  /// Makes the table.
  const IndexTable({required this.table, this.columns = const {}});

  /// The name of the table, for example `products`.
  final String table;

  /// The column of each sort field, by the name of the field in the contract.
  final Map<String, String> columns;

  /// Gives the column of the [field]: the column in [columns], else the name of the field in snake case.
  String columnOf(String field) =>
      columns[field] ?? field.replaceAllMapped(RegExp('[A-Z]'), (match) => '_${match[0]!.toLowerCase()}');
}
