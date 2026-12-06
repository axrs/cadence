/// The command `cadence routes`.
library;

import 'dart:convert';
import 'dart:io';

import 'app_runner.dart';
import 'cadence_config.dart';
import 'contracts_command.dart';
import 'exit_codes.dart';
import 'runner_result.dart';

part 'route_indexes.dart';

/// Runs `cadence routes` for the [config] of the service in [directory], and gives the exit code.
///
/// The command builds the app with the tooling root, and writes the listing of its routes to [out]: the
/// `RouteListing` of `App.describe`. The listing has the method, the path, the endpoint, the authentication, the
/// scopes and the idempotency of each route, and the warnings of the app.
///
/// - If [json] is `true`, writes the listing as JSON. Else writes it as a table.
/// - If [anonymous] is `true`, the listing has only the routes that an anonymous caller can call.
///
/// The exit code is:
///
/// - [exitOk] if the app builds.
/// - [exitProblem] if the build has issues, or the runner gives no result.
/// - [exitConfig] if a function of the configuration does not agree with its contract.
///
/// This method does not throw.
Future<int> routes(
  CadenceConfig config, {
  required Directory directory,
  required AppRunner runner,
  required StringSink out,
  required StringSink err,
  bool json = false,
  bool anonymous = false,
}) async {
  final (result, code) = await runRunner(
    config,
    'routes',
    routesRunnerSource(config, anonymous: anonymous),
    directory: directory,
    runner: runner,
    err: err,
  );
  if (result == null) return code;
  if (buildFailed(err, result, 'there is no listing of the routes')) return exitProblem;
  out.writeln(json ? const JsonEncoder.withIndent('  ').convert(result['listing']) : result['text']);
  return exitOk;
}

/// Runs `cadence routes --uses <contract>` for the [config] of the service in [directory], and gives the exit code.
///
/// The command finds the [contract] in the contract snapshot of each known version (see [contractUses]). Then it
/// writes each endpoint that the contract gets to, with the method, the path, and the versions and the parts that use
/// the contract. A nested contract gets to each endpoint that uses a contract that has it. If an event uses the
/// contract, the command writes a line for the event.
///
/// The exit code is:
///
/// - [exitOk] if the command wrote the endpoints.
/// - [exitProblem] if the build has issues, the runner gives no result, or there is no contract [contract].
/// - [exitConfig] if a function of the configuration does not agree with its contract.
///
/// This method does not throw.
Future<int> routeUses(
  CadenceConfig config,
  String contract, {
  required Directory directory,
  required AppRunner runner,
  required StringSink out,
  required StringSink err,
}) async {
  final (export, code) = await runExport(config, 'routes', directory: directory, runner: runner, err: err);
  if (export == null) return code;
  final use = contractUses(export.versions)[contract];
  if (use == null) {
    err.writeln('There is no contract $contract. Run cadence contracts to list the contracts.');
    return exitProblem;
  }
  final parts = _usesByEndpoint(use.uses);
  out
    ..writeln('$contract gets to ${parts.length} place(s):')
    ..writeln(textTable(['METHOD', 'PATH', 'ENDPOINT', 'USES'], _useRows(export.routes, parts)));
  return exitOk;
}

/// The key of the uses of a contract by an event, in the result of [_usesByEndpoint].
const _event = '@event';

/// Gives the parts that use a contract, by the endpoint. The uses of an event have the key [_event].
///
/// Each of the [uses] is `v<version> <endpoint> <part>`, or `v<version> event`.
Map<String, List<String>> _usesByEndpoint(Iterable<String> uses) {
  final parts = <String, List<String>>{};
  for (final text in uses) {
    final [version, ...rest] = text.split(' ');
    final (key, part) = rest.length < 2 ? (_event, version) : (rest.first, '$version ${rest.skip(1).join(' ')}');
    (parts[key] ??= []).add(part);
  }
  return parts;
}

/// Gives a row for each endpoint of the [parts]: the method, the path, the endpoint and the parts that use the
/// contract. An event has the method `EVENT`.
List<List<String>> _useRows(Map<String, Map<String, Object?>> routes, Map<String, List<String>> parts) => [
  for (final MapEntry(key: endpoint, value: found) in parts.entries)
    if (endpoint == _event)
      ['EVENT', '', '', found.join(', ')]
    else
      [
        '${routes[endpoint]?['method'] ?? ''}',
        '${routes[endpoint]?['path'] ?? ''}',
        endpoint,
        found.join(', '),
      ],
];

/// Gives the [rows] as a table with the [headers], with two spaces between the columns.
String textTable(List<String> headers, List<List<String>> rows) {
  final widths = [
    for (var i = 0; i < headers.length; i++)
      // The lists have the same length, so the index is always in the range.
      // ignore: avoid-unsafe-collection-methods
      rows.fold(headers[i].length, (width, row) => row[i].length > width ? row[i].length : width),
  ];
  return [
    for (final row in [headers, ...rows])
      // The lists have the same length, so the index is always in the range.
      // ignore: avoid-unsafe-collection-methods
      [for (var i = 0; i < row.length; i++) i == row.length - 1 ? row[i] : row[i].padRight(widths[i])].join('  '),
  ].join('\n');
}

/// Gives the [name] of an index in at most 63 characters, the limit of Postgres.
///
/// If the name is longer, the result is the first 54 characters, `_` and a hash of the full name. Thus two long
/// names with the same start give two different names.
String _shortName(String name) {
  if (name.length <= 63) return name;
  // FNV-1a with 32 bits: a short hash that is the same on each run.
  var hash = 0x811c9dc5;
  for (final unit in utf8.encode(name)) {
    hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
  }
  return '${name.substring(0, 54)}_${hash.toRadixString(16).padLeft(8, '0')}';
}
