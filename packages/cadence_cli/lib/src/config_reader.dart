part of 'cadence_config.dart';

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
    issues.addAll([
      for (final extra in endpoint.keys.where((field) => field != 'table' && field != 'columns'))
        Issue(UnknownField('$extra'), at: at / '$extra', atKey: true),
    ]);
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
