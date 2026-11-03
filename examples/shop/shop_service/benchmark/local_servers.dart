/// Runs the load benchmark on each local server, one after the other, and writes one table.
///
/// Run `dart run benchmark/local_servers.dart` in `examples/shop/shop_service`. For each round, the runner runs
/// `benchmark/load.dart` on each server in its own process:
///
/// - shelf (`bin/server.dart`).
/// - relic (`bin/relic_server.dart`).
/// - dart_frog in mode A (`bin/dart_frog_routes_server.dart`) and in mode B (`bin/dart_frog_server.dart`).
/// - `cadence_server` with one worker, and with one worker for each processor (`bin/cadence_server.dart`).
///
/// The second round runs the servers in the opposite sequence, and so on. Thus a slow start of the machine does not
/// go to one server only. The table gives the mean of the rounds for each server.
///
/// The options are `--rounds` (default 2), `--seconds` (default 10), `--warmup` (default 3), `--concurrency`
/// (default 64), `--clients` (default 8) and `--workers` (the workers of the last row, default the number of
/// processors). Compare the rows of one run only. Two runs on the same machine can give different numbers.
library;

import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> arguments) async {
  int value(String name, int fallback) {
    final index = arguments.indexOf('--$name');
    // The check above keeps the index in the range of the list.
    // ignore: avoid-unsafe-collection-methods
    return index < 0 || index + 1 >= arguments.length ? fallback : int.parse(arguments[index + 1]);
  }

  final rounds = value('rounds', 2);
  final load = [
    for (final name in ['seconds', 'warmup', 'concurrency', 'clients']) ...[
      '--$name',
      '${value(name, const {'seconds': 10, 'warmup': 3, 'concurrency': 64, 'clients': 8}[name]!)}',
    ],
  ];
  final cores = value('workers', Platform.numberOfProcessors);
  final servers = <_Server>[
    const _Server('shelf, one isolate', 'bin/server.dart'),
    const _Server('relic, one isolate', 'bin/relic_server.dart'),
    const _Server('dart_frog mode A, file routes', 'bin/dart_frog_routes_server.dart'),
    const _Server('dart_frog mode B, `cadenceApp`', 'bin/dart_frog_server.dart'),
    const _Server('`cadence_server`, 1 worker', 'bin/cadence_server.dart'),
    _Server('`cadence_server`, $cores workers', 'bin/cadence_server.dart', workers: cores),
  ];
  final results = {for (final server in servers) server: <Map<String, double>>[]};
  for (var round = 0; round < rounds; round++) {
    for (final server in round.isEven ? servers : servers.reversed) {
      stdout.writeln('Round ${round + 1} of $rounds: ${server.name}');
      final measured = await _measure(server, load);
      if (measured == null) {
        exitCode = 1;
        return;
      }
      results[server]!.add(measured);
      stdout.writeln(
        '  ${measured['Requests per second']!.round()} requests per second, p99 '
        '${measured['p99 latency'] ?? '-'} ms',
      );
    }
  }
  _report(results, rounds, load);
}

/// One server of the benchmark: its [name] in the table, its [script], and its number of [workers].
final class _Server {
  const _Server(this.name, this.script, {this.workers = 1});

  final String name;
  final String script;
  final int workers;
}

/// The rows of the table of `benchmark/load.dart` that the runner reads.
const _rows = [
  'Requests per second',
  'p50 latency',
  'p99 latency',
  'Maximum latency',
  'Peak RSS of all processes',
];

/// Runs `benchmark/load.dart` on the [server] with the options of the [load], and gives the value of each row in
/// [_rows]. If the benchmark fails, writes its output to the standard error and gives `null`.
Future<Map<String, double>?> _measure(_Server server, List<String> load) async {
  final directory = File.fromUri(Platform.script).parent.parent.path;
  final result = await Process.run(Platform.resolvedExecutable, [
    'benchmark/load.dart',
    '--script',
    server.script,
    '--workers',
    '${server.workers}',
    ...load,
  ], workingDirectory: directory);
  final text = '${result.stdout}';
  final values = <String, double>{};
  for (final line in const LineSplitter().convert(text)) {
    for (final row in _rows) {
      if (line.startsWith('| $row | ')) {
        values[row] = double.parse(RegExp(r'[0-9.]+').firstMatch(line.substring(row.length + 4))![0]!);
      }
    }
  }
  if (result.exitCode != 0 || values.length != _rows.length) {
    stderr
      ..writeln('The benchmark of ${server.name} failed with the exit code ${result.exitCode}.')
      ..writeln(text)
      ..writeln(result.stderr);
    return null;
  }
  return values;
}

/// Writes the mean of the rounds of each server as a Markdown table to the standard output.
void _report(Map<_Server, List<Map<String, double>>> results, int rounds, List<String> load) {
  double mean(List<Map<String, double>> runs, String row) =>
      runs.map((run) => run[row]!).reduce((a, b) => a + b) / runs.length;
  stdout
    ..writeln()
    ..writeln(
      'Dart ${Platform.version.split(' ').first} (JIT), ${Platform.operatingSystem}, '
      '${Platform.numberOfProcessors} logical processors. Options: ${load.join(' ')}. Rounds: $rounds. Each value is the mean of the rounds.',
    )
    ..writeln()
    ..writeln('| Server | Requests per second | p50 | p99 | Maximum | Peak RSS, all processes |')
    ..writeln('|---|---|---|---|---|---|');
  for (final MapEntry(key: server, value: runs) in results.entries) {
    final perRound = [for (final run in runs) run['Requests per second']!.round()].join(', ');
    stdout.writeln(
      '| ${server.name} | ${mean(runs, 'Requests per second').round()} ($perRound) | '
      '${mean(runs, 'p50 latency').toStringAsFixed(2)} ms | ${mean(runs, 'p99 latency').toStringAsFixed(2)} ms | '
      '${mean(runs, 'Maximum latency').toStringAsFixed(2)} ms | '
      '${mean(runs, 'Peak RSS of all processes').round()} MiB |',
    );
  }
}
