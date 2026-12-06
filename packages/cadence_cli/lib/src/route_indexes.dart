part of 'routes_command.dart';

/// Runs `cadence routes --indexes` for the [config] of the service in [directory], and gives the exit code.
///
/// The command finds each sort that an endpoint declares in the contract snapshot of each known version. For each
/// sort field, the endpoint needs an index on the field and the tie breaker of the sort. The command writes these
/// indexes. An index on `(a, b)` also serves the sort in the other direction, so the command writes no direction.
///
/// The names are the names of the fields in the contract. The store maps each field to a column, so use the name
/// of the column in your SQL.
///
/// The exit code is:
///
/// - [exitOk] if the app builds.
/// - [exitProblem] if the build has issues, or the runner gives no result.
/// - [exitConfig] if a function of the configuration does not agree with its contract.
///
/// This method does not throw.
Future<int> routeIndexes(
  CadenceConfig config, {
  required Directory directory,
  required AppRunner runner,
  required StringSink out,
  required StringSink err,
  String? sqlFile,
}) async {
  final (export, code) = await runExport(config, 'routes', directory: directory, runner: runner, err: err);
  if (export == null) return code;
  final found = sortIndexes(export.versions);
  if (found.isEmpty) {
    out.writeln('No endpoint declares a sort, so the app needs no index for a sort.');
    return exitOk;
  }
  if (sqlFile != null) return _writeIndexSql(config, export.routes, found, path: sqlFile, out: out, err: err);
  out
    ..writeln(textTable(['ENDPOINT', 'PATH', 'VERSIONS', 'INDEX'], _indexRows(export.routes, found)))
    ..writeln()
    ..writeln('The names are fields of the contracts. Use the column of each field in the index.');
  return exitOk;
}

/// The index that a sort field of an endpoint needs, with the versions that declare the sort.
typedef _SortIndex = ({String endpoint, List<String> columns, List<String> versions});

/// A statement that makes an index, with the endpoints that need the index.
typedef _IndexStatement = ({List<String> endpoints, String sql});

/// Gives a row for each of the [found] indexes: the endpoint, the path, the versions and the fields of the index.
List<List<String>> _indexRows(Map<String, Map<String, Object?>> routes, List<_SortIndex> found) => [
  for (final (:endpoint, :columns, :versions) in found)
    [
      endpoint,
      '${routes[endpoint]?['path'] ?? ''}',
      [for (final version in versions) 'v$version'].join(', '),
      '(${columns.join(', ')})',
    ],
];

/// Writes the statements of the [found] indexes to the file [path], with the tables and the columns of
/// `indexes` in the [config]. The command does not connect to the database.
///
/// Two endpoints that need the same index on the same table get one statement. If an endpoint has no table in the
/// configuration, the file has a comment in place of its statements, and the exit code is [exitProblem].
Future<int> _writeIndexSql(
  CadenceConfig config,
  Map<String, Map<String, Object?>> routes,
  List<_SortIndex> found, {
  required String path,
  required StringSink out,
  required StringSink err,
}) async {
  final statements = _indexStatements(config.indexes, found);
  final missing = {
    for (final (:endpoint, columns: _, versions: _) in found)
      if (config.indexes[endpoint] == null) endpoint,
  };
  if (!await _writeFile(err, path, _indexSqlText(routes, statements.values, missing))) return exitProblem;
  out.writeln('cadence routes: ${statements.length} index statement(s) are in $path.');
  if (missing.isEmpty) return exitOk;
  err.writeln(
    'cadence routes: these endpoints have no table in indexes of ${CadenceConfig.fileName}: ${missing.join(', ')}.',
  );
  return exitProblem;
}

/// Gives the statement of each of the [found] indexes on the tables of the [indexes], by the table and the columns.
///
/// An endpoint with no table has no statement.
Map<String, _IndexStatement> _indexStatements(Map<String, IndexTable> indexes, List<_SortIndex> found) {
  final statements = <String, _IndexStatement>{};
  for (final (:endpoint, :columns, versions: _) in found) {
    final table = indexes[endpoint];
    if (table == null) continue;
    final (:key, :sql) = _indexStatement(table, columns);
    final (:endpoints, sql: _) = statements[key] ??= (endpoints: <String>[], sql: sql);
    if (!endpoints.contains(endpoint)) endpoints.add(endpoint);
  }
  return statements;
}

/// Gives the statement that makes an index on the [table] for the fields [columns], with the table and the columns
/// as its key.
({String key, String sql}) _indexStatement(IndexTable table, List<String> columns) {
  final names = [for (final field in columns) table.columnOf(field)];
  final index = _shortName('${table.table.replaceAll('.', '_')}_${names.join('_')}_idx');
  return (
    key: '${table.table}(${names.join(',')})',
    sql: 'create index if not exists $index on ${table.table} (${names.join(', ')});',
  );
}

/// Gives the text of the SQL file: the [statements] with the endpoints and paths of the [routes], then a comment for
/// each endpoint of [missing].
String _indexSqlText(
  Map<String, Map<String, Object?>> routes,
  Iterable<_IndexStatement> statements,
  Set<String> missing,
) => [
  '-- The indexes of the sorts of the endpoints. cadence routes --indexes --sql wrote this file.',
  '-- Add the statements to a migration of the database. cadence does not connect to the database.',
  for (final (:endpoints, :sql) in statements) ...[
    '',
    '-- ${[for (final endpoint in endpoints) '$endpoint ${routes[endpoint]?['path'] ?? ''}'.trim()].join(', ')}',
    sql,
  ],
  for (final endpoint in missing) ...[
    '',
    '-- $endpoint: no statement. Add indexes.$endpoint.table to ${CadenceConfig.fileName}.',
  ],
  '',
].join('\n');

/// Writes the [text] to the file [path], and makes its folder. Gives whether the write passed.
///
/// If the write fails, writes the error to [err].
Future<bool> _writeFile(StringSink err, String path, String text) async {
  try {
    final file = File(path);
    await file.parent.create(recursive: true);
    await file.writeAsString(text);
    return true;
  } on Object catch (error) {
    err.writeln('cadence routes: the file $path cannot be written: $error');
    return false;
  }
}

/// Gives the index that each sort field of an endpoint needs, with the versions that declare it.
///
/// The [snapshots] are the contract snapshots by the name of the version. A sort is a schema description with the
/// constraints `sorts` and `tieBreaker`. For each field of `sorts`, the index has the field and then the tie breaker.
/// If the field is the tie breaker, the index has only the field. Each index has the endpoint, the fields of the
/// index, and the versions that declare the sort.
List<({String endpoint, List<String> columns, List<String> versions})> sortIndexes(
  Map<String, Map<String, Object?>> snapshots,
) {
  final found = <String, _SortIndex>{};
  for (final (:version, :endpoint, :columns) in _sorts(snapshots)) {
    final (:versions, endpoint: _, columns: _) = found['$endpoint ${columns.join(',')}'] ??= (
      endpoint: endpoint,
      columns: columns,
      versions: [],
    );
    if (!versions.contains(version)) versions.add(version);
  }
  return found.values.toList();
}

/// Gives the fields of each index that a sort of an endpoint needs, in each version of the [snapshots].
Iterable<({String version, String endpoint, List<String> columns})> _sorts(
  Map<String, Map<String, Object?>> snapshots,
) sync* {
  for (final MapEntry(key: version, value: snapshot) in snapshots.entries) {
    for (final MapEntry(key: name, value: endpoint) in snapshot.entries) {
      if (name.startsWith('@') || endpoint is! Map<String, Object?>) continue;
      for (final columns in _sortColumns(endpoint['incoming'])) {
        yield (version: version, endpoint: name, columns: columns);
      }
    }
  }
}

/// Gives the fields of the index of each sort field in the description [node], and in the descriptions in it.
Iterable<List<String>> _sortColumns(Object? node) sync* {
  if (node is! Map<String, Object?>) return;
  if (node['constraints'] case {'sorts': final List<Object?> sorts, 'tieBreaker': final String tieBreaker}) {
    for (final field in sorts.whereType<String>()) {
      yield [field, if (field != tieBreaker) tieBreaker];
    }
  }
  if (node['children'] case final Map<String, Object?> children) {
    for (final child in children.values) {
      yield* _sortColumns(child);
    }
  }
}
