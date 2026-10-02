/// The configuration of a service for the command line: `cadence.yaml`.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:yaml/yaml.dart';

/// A reference to a top-level function in a library, in the form `package:shop_service/app.dart#buildShopApp`.
final class FunctionRef {
  /// Makes the reference to the function [name] in the [library].
  const FunctionRef(this.library, this.name);

  /// The URI of the library, for example `package:shop_service/app.dart`.
  final Uri library;

  /// The name of the function, for example `buildShopApp`.
  final String name;

  /// The name of the package of the [library], for example `shop_service`.
  String get package => library.pathSegments.first;

  static final _pattern = RegExp(r'^(package:[a-z_][a-z0-9_]*/[^#\s]+\.dart)#([A-Za-z_$][A-Za-z0-9_$]*)$');

  /// The format of a reference, for the issues.
  static const format = Format.pattern('function reference');

  /// Reads a reference from [text].
  ///
  /// If the text is not in the form `package:<package>/<path>.dart#<function>`, gives `Fail` with `InvalidFormat`.
  static Checked<FunctionRef> parse(String text, {IssuePath at = IssuePath.root}) {
    final match = _pattern.firstMatch(text.trim());
    if (match == null) {
      return Fail(
        Issues.of(
          Issue(
            const InvalidFormat(format),
            at: at,
            received: Recorded(text),
            hint: const Because(
              'give package:<package>/<path>.dart#<function>, for example package:shop/app.dart#buildApp',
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
  });

  /// The name of the file.
  static const fileName = 'cadence.yaml';

  static const _keys = ['app', 'roots', 'auth', 'environments'];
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

  /// Reads `cadence.yaml` in [directory]. The default is the current directory.
  ///
  /// If the file does not exist, gives `Fail` with `Required` at the root. If the file cannot be read, gives
  /// `Fail` with `Unavailable`. Else gives the result of [parse]. This method does not throw.
  static Future<Checked<CadenceConfig>> load([Directory? directory]) async {
    final file = File('${(directory ?? Directory.current).path}${Platform.pathSeparator}$fileName');
    final String text;
    try {
      if (!await file.exists()) {
        return Fail(
          Issues.of(
            Issue(
              const Required(),
              hint: Because('there is no $fileName in ${file.parent.path}. Run the command at the root of a service'),
            ),
          ),
        );
      }
      text = await file.readAsString();
    } on Object catch (error) {
      return Fail(Issues.of(Issue(const Unavailable(), hint: Because('$fileName cannot be read: $error'))));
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
        Issues.of(Issue(Malformed('yaml', error.span?.start.offset), hint: Because(error.message))),
      );
    }
    final issues = <Issue>[];
    if (document is! Map) {
      return Fail(Issues.of(Issue(TypeMismatch(expected: DataType.object, received: _typeOf(document)))));
    }
    for (final key in document.keys) {
      if (!_keys.contains(key)) issues.add(Issue(UnknownField('$key'), at: IssuePath.root / '$key', atKey: true));
    }

    FunctionRef? ref(Object? value, IssuePath at, {required bool required}) {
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
              TypeMismatch(expected: DataType.string, received: _typeOf(value)),
              at: at,
            ),
          );
          return null;
      }
    }

    final app = ref(document['app'], IssuePath.root / 'app', required: true);
    final roots = document['roots'];
    FunctionRef? tooling;
    FunctionRef? dev;
    final rootsAt = IssuePath.root / 'roots';
    if (roots == null) {
      issues.add(Issue(const Required(), at: rootsAt));
    } else if (roots is! Map) {
      issues.add(
        Issue(
          TypeMismatch(expected: DataType.object, received: _typeOf(roots)),
          at: rootsAt,
        ),
      );
    } else {
      for (final key in roots.keys) {
        if (!_roots.contains(key)) issues.add(Issue(UnknownField('$key'), at: rootsAt / '$key', atKey: true));
      }
      tooling = ref(roots['tooling'], rootsAt / 'tooling', required: true);
      dev = ref(roots['dev'], rootsAt / 'dev', required: false);
    }

    FunctionRef? devAuth;
    FunctionRef? localAuth;
    final authAt = IssuePath.root / 'auth';
    switch (document['auth']) {
      case null:
        break;
      case final Map<Object?, Object?> auth:
        for (final key in auth.keys) {
          if (!_auth.contains(key)) issues.add(Issue(UnknownField('$key'), at: authAt / '$key', atKey: true));
        }
        devAuth = ref(auth['dev'], authAt / 'dev', required: false);
        localAuth = ref(auth['local'], authAt / 'local', required: false);
      case final other:
        issues.add(
          Issue(
            TypeMismatch(expected: DataType.object, received: _typeOf(other)),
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
          final at = environmentsAt / '$key';
          if (value is! Map) {
            issues.add(
              Issue(
                TypeMismatch(expected: DataType.object, received: _typeOf(value)),
                at: at,
              ),
            );
            continue;
          }
          environments['$key'] = {
            for (final MapEntry(key: name, value: setting) in value.entries)
              if (setting is Map || setting is List) ..._wrong(issues, at / '$name', setting) else '$name': '$setting',
          };
        }
      case final other:
        issues.add(
          Issue(
            TypeMismatch(expected: DataType.object, received: _typeOf(other)),
            at: environmentsAt,
          ),
        );
    }

    if (issues.isNotEmpty) return Fail(Issues.of(issues.first, issues.skip(1)));
    return Pass(
      CadenceConfig(
        app: app!,
        tooling: tooling!,
        dev: dev,
        devAuth: devAuth,
        localAuth: localAuth,
        environments: environments,
      ),
    );
  }

  /// Adds a `TypeMismatch` for a setting that is not a text, and gives no entry.
  static Map<String, String> _wrong(List<Issue> issues, IssuePath at, Object? value) {
    issues.add(
      Issue(
        TypeMismatch(expected: DataType.string, received: _typeOf(value)),
        at: at,
      ),
    );
    return const {};
  }

  static DataType _typeOf(Object? value) => switch (value) {
    null => DataType.nullValue,
    String() => DataType.string,
    int() => DataType.integer,
    num() => DataType.number,
    bool() => DataType.boolean,
    Map() => DataType.object,
    _ => DataType.array,
  };

  @override
  String toString() => 'CadenceConfig($app, tooling: $tooling${dev == null ? '' : ', dev: $dev'})';
}
