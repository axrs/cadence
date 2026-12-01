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
    final functions = <String, List<String>>{};
    for (final entry in found.entries) {
      final endpoints = _function(issues, at / 'functions', entry);
      if (endpoints != null) functions['${entry.key}'] = endpoints;
    }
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

/// The functions that `cadence.yaml` names in `app`, `roots` and `auth`.
typedef _Refs = ({
  FunctionRef? app,
  FunctionRef? tooling,
  FunctionRef? dev,
  FunctionRef? devAuth,
  FunctionRef? localAuth,
});

/// The name of a table or of a column in SQL, with an optional schema.
final _sqlName = RegExp(r'^[A-Za-z_][A-Za-z0-9_.]*$');

/// The other settings of `cadence.yaml`.
typedef _Rest = ({
  Map<String, Map<String, String>> environments,
  Map<String, List<String>> lambdaFunctions,
  Map<String, IndexTable> indexes,
  String? namespace,
  FunctionRef? config,
});

/// Reads the parts of `cadence.yaml`, and collects the issues of each part.
final class _Reader {
  /// The issues of the parts that the reader read.
  final issues = <Issue>[];

  /// If each part is correct, gives the config that [make] makes. Else gives a `Fail` with each issue.
  Checked<CadenceConfig> finish(CadenceConfig Function() make) => switch (Issues.tryOf(issues)) {
    final found? => Fail(found),
    null => Pass(make()),
  };

  /// Adds an issue for each key of the [map] that is not in [keys].
  void unknownKeys(Map<Object?, Object?> map, List<String> keys, IssuePath at) {
    for (final key in map.keys) {
      if (!keys.contains(key)) issues.add(Issue(UnknownField('${key ?? ''}'), at: at / '${key ?? ''}', atKey: true));
    }
  }

  /// Gives the map at [at], or `null`. Adds an issue if the [value] is not a map, or if it is absent and [required].
  Map<Object?, Object?>? mapAt(IssuePath at, Object? value, {required bool required}) {
    if (value is Map<Object?, Object?>) return value;
    if (value != null) {
      issues.add(
        Issue(
          TypeMismatch(expected: .object, received: CadenceConfig._typeOf(value)),
          at: at,
        ),
      );
    } else if (required) {
      issues.add(Issue(const Required(), at: at));
    }
    return null;
  }

  /// Reads the reference to a function at [at]. Adds an issue if it is wrong, or if it is absent and [required].
  FunctionRef? ref(IssuePath at, Object? value, {required bool required}) {
    if (value == null && required) issues.add(Issue(const Required(), at: at));
    if (value == null) return null;
    if (value is! String) {
      issues.add(
        Issue(
          TypeMismatch(expected: .string, received: CadenceConfig._typeOf(value)),
          at: at,
        ),
      );
      return null;
    }
    return switch (FunctionRef.parse(value, at: at)) {
      Fail(issues: final found) => _none(found),
      Pass(:final value) => value,
    };
  }

  /// Adds the issues [found], and gives `null`.
  FunctionRef? _none(Issues found) {
    issues.addAll(found);
    return null;
  }

  /// Reads the `tooling` and the `dev` roots.
  (FunctionRef?, FunctionRef?) roots(Object? value) {
    final at = IssuePath.root / 'roots';
    final roots = mapAt(at, value, required: true);
    if (roots == null) return (null, null);
    unknownKeys(roots, CadenceConfig._roots, at);
    return (ref(at / 'tooling', roots['tooling'], required: true), ref(at / 'dev', roots['dev'], required: false));
  }

  /// Reads the `dev` and the `local` authenticators.
  (FunctionRef?, FunctionRef?) auth(Object? value) {
    final at = IssuePath.root / 'auth';
    final auth = mapAt(at, value, required: false);
    if (auth == null) return (null, null);
    unknownKeys(auth, CadenceConfig._auth, at);
    return (ref(at / 'dev', auth['dev'], required: false), ref(at / 'local', auth['local'], required: false));
  }

  /// Reads the settings of each environment.
  Map<String, Map<String, String>> environments(Object? value) {
    final at = IssuePath.root / 'environments';
    final found = mapAt(at, value, required: false);
    if (found == null) return const {};
    return {
      for (final MapEntry(:key, :value) in found.entries)
        if (mapAt(at / '${key ?? ''}', value, required: true) case final settings?)
          '${key ?? ''}': _settings(at / '${key ?? ''}', settings),
    };
  }

  /// Reads the `namespace`. Adds an issue if it is not a text that agrees with `Problem.namespacePattern`.
  String? namespace(Object? value) {
    final at = IssuePath.root / 'namespace';
    if (value == null) return null;
    if (value is! String) {
      issues.add(
        Issue(
          TypeMismatch(expected: .string, received: CadenceConfig._typeOf(value)),
          at: at,
        ),
      );
      return null;
    }
    if (Problem.namespacePattern.hasMatch(value)) return value;
    issues.add(_badNamespace(at, value));
    return null;
  }

  /// Gives the issue of a namespace [value] that does not agree with `Problem.namespacePattern`.
  Issue _badNamespace(IssuePath at, String value) => Issue(
    const InvalidFormat(Format.pattern('namespace')),
    at: at,
    received: Recorded(value),
    hint: const Because('The namespace is not correct. Use a lowercase letter, then lowercase letters, digits or _.'),
  );

  /// Reads `indexes: {<endpoint>: {table: <name>, columns: {<field>: <column>}}}`, and adds an issue for each
  /// problem.
  Map<String, IndexTable> indexes(Object? value) {
    final at = IssuePath.root / 'indexes';
    final found = mapAt(at, value, required: false);
    if (found == null) return const {};
    return {
      for (final MapEntry(:key, :value) in found.entries)
        if (mapAt(at / '$key', value, required: true) case final endpoint?) '$key': ?_indexOf(at / '$key', endpoint),
    };
  }

  /// Reads the table and the columns of the index of one endpoint, or gives `null` if the table is not a text.
  IndexTable? _indexOf(IssuePath at, Map<Object?, Object?> endpoint) {
    for (final extra in endpoint.keys.where((field) => field != 'table' && field != 'columns')) {
      issues.add(Issue(UnknownField('$extra'), at: at / '$extra', atKey: true));
    }
    final table = endpoint['table'];
    if (table is! String || !_sqlName.hasMatch(table)) {
      issues.add(
        Issue(
          table == null ? const Required() : const InvalidFormat(Format.pattern('SQL name')),
          at: at / 'table',
          hint: const Because('Give the name of the table, for example products or shop.products.'),
        ),
      );
    }
    final columns = _columns(at / 'columns', endpoint['columns']);
    return table is String ? IndexTable(table: table, columns: columns) : null;
  }

  /// Reads the column of each field. A column is an SQL name with no schema.
  Map<String, String> _columns(IssuePath at, Object? value) {
    final found = mapAt(at, value, required: false);
    if (found == null) return {};
    final columns = <String, String>{};
    for (final MapEntry(key: field, value: column) in found.entries) {
      if (column is String && _sqlName.hasMatch(column) && !column.contains('.')) {
        columns['${field ?? ''}'] = column;
      } else {
        issues.add(Issue(const InvalidFormat(Format.pattern('SQL name')), at: at / '${field ?? ''}'));
      }
    }
    return columns;
  }

  /// Reads the [settings] of one environment. Each setting is a text.
  Map<String, String> _settings(IssuePath at, Map<Object?, Object?> settings) => {
    for (final MapEntry(key: name, value: setting) in settings.entries)
      // An empty setting is `null` in YAML. Do not write it as the text `null`.
      if (setting == null || setting is Map || setting is List)
        ...CadenceConfig._wrong(issues, at / '$name', setting)
      else
        '$name': '$setting',
  };
}
