/// Measures the shop service on a local machine: the latency, the requests per second, the memory and the cost of
/// the trace.
///
/// Run `dart run benchmark/load.dart` in `examples/shop/shop_service`. The benchmark does these steps:
///
/// 1. Start the server script in a different process: `bin/server.dart` (shelf), `bin/relic_server.dart`,
///    `bin/dart_frog_server.dart` (mode B), `bin/dart_frog_routes_server.dart` (mode A) or `bin/cadence_server.dart`.
/// 2. Send `GET /products/prd_1` from many clients at the same time, first to warm the server and then to measure.
/// 3. Read the resident memory (RSS) of the server processes while the load runs: the largest process, and the sum
///    of all processes of the server.
/// 4. In this process, record the steps of one GetProduct trace again many times, and measure the time.
/// 5. Write the results as a Markdown table.
///
/// The options are `--seconds` (default 10), `--warmup` (default 3), `--concurrency` (default 32), `--port`
/// (default 8181), `--script` (default `bin/server.dart`) and `--workers` (the number of workers of
/// `bin/cadence_server.dart`, default 1) and `--clients` (the number of isolates of the client, default 1). One
/// isolate of the client sends about 3,000 requests in each second. Give more isolates to load more workers. The server writes a log line for each request, and the benchmark reads and drops the lines. Thus
/// the result includes the cost of the log, as in production.
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:cadence/cadence.dart';
import 'package:shop_service/shop_service.dart';

/// Runs the steps of the benchmark, and stops the server at the end.
Future<void> main(List<String> arguments) async {
  final options = _Options.parse(arguments);
  final server = await _startServer(options);
  try {
    final url = Uri.parse('http://localhost:${options.port}/products/prd_1');
    stdout.writeln('Warm-up: ${options.warmup} s, ${options.concurrency} clients.');
    await _loadIn(options.clients, url, options.concurrency, Duration(seconds: options.warmup));
    stdout.writeln('Load: ${options.seconds} s, ${options.concurrency} clients.');
    final memory = _MemorySampler(server.pid)..start();
    final load = await _loadIn(options.clients, url, options.concurrency, Duration(seconds: options.seconds));
    await memory.stop();
    final trace = await _traceCost();
    _report(options, load, memory, trace);
  } finally {
    await _stop(server);
  }
}

/// The options of the command line.
final class _Options {
  /// Makes the options.
  _Options(this.seconds, this.warmup, this.concurrency, this.port, this.script, this.workers, this.clients);

  /// Reads the options from the [arguments]. A missing option gets its default.
  factory _Options.parse(List<String> arguments) {
    int value(String name, int fallback) {
      final index = arguments.indexOf('--$name');
      // The check above keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      return index < 0 || index + 1 >= arguments.length ? fallback : int.parse(arguments[index + 1]);
    }

    final script = arguments.indexOf('--script');
    return _Options(
      value('seconds', 10),
      value('warmup', 3),
      value('concurrency', 32),
      value('port', 8181),
      // The check above keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      script < 0 || script + 1 >= arguments.length ? 'bin/server.dart' : arguments[script + 1],
      value('workers', 1),
      value('clients', 1),
    );
  }

  /// The time of the load, in seconds.
  final int seconds;

  /// The time of the warm-up, in seconds.
  final int warmup;

  /// The number of clients at the same time.
  final int concurrency;

  /// The port of the server.
  final int port;

  /// The script of the server, from the root of the package.
  final String script;

  /// The number of workers of `bin/cadence_server.dart`.
  final int workers;

  /// The number of isolates of the client.
  final int clients;
}

/// Starts the server of the [options], and waits until it listens. The benchmark reads and drops the log of the
/// server.
///
/// The supervisor of `bin/cadence_server.dart` writes `Listening on` when its first worker is ready. Thus the
/// benchmark also waits for the line of the last worker.
Future<Process> _startServer(_Options options) async {
  final directory = File.fromUri(Platform.script).parent.parent.path;
  final server = await Process.start(
    Platform.resolvedExecutable,
    [options.script],
    workingDirectory: directory,
    environment: {'PORT': '${options.port}', 'WORKERS': '${options.workers}'},
  );
  final listening = Completer<void>();
  final last = 'Worker ${options.workers - 1} listening on';
  final supervised = options.script.contains('cadence_server');
  var text = '';
  var public = false;
  var workers = !supervised;
  server.stdout.listen((chunk) {
    if (listening.isCompleted) return;
    // Keep only the end of the output, so that a line in two chunks is still found.
    text = '${text.length > 200 ? text.substring(text.length - 200) : text}${String.fromCharCodes(chunk)}';
    public = public || text.contains('Listening on');
    workers = workers || text.contains(last);
    if (public && workers) listening.complete();
  });
  server.stderr.listen(stderr.add);
  unawaited(
    server.exitCode.then((code) {
      if (!listening.isCompleted) {
        listening.completeError(StateError('The server stopped with the exit code $code.'), .current);
      }
    }),
  );
  try {
    await listening.future.timeout(const Duration(minutes: 3));
  } on Object {
    await _stop(server);
    rethrow;
  }
  return server;
}

/// The result of a load.
final class _Load {
  _Load(this.latencies, this.errors, this.elapsed);

  /// The latency of each request, in microseconds, in order.
  final List<int> latencies;

  /// The number of requests that did not give `200`.
  final int errors;

  /// The time of the load.
  final Duration elapsed;

  /// The number of requests in each second.
  double get perSecond => latencies.length / (elapsed.inMicroseconds / Duration.microsecondsPerSecond);

  /// The latency at the [fraction] of the sorted latencies, for example `0.99`.
  int percentile(double fraction) => latencies[((latencies.length - 1) * fraction).round()];
}

/// Sends requests to [url] from [concurrency] clients for the [duration], in [isolates] isolates.
///
/// Each isolate has its part of the clients. The result has the latencies of all isolates.
Future<_Load> _loadIn(int isolates, Uri url, int concurrency, Duration duration) async {
  final parts = await Future.wait([
    for (var i = 0; i < isolates; i++)
      Isolate.run(() => _load(url, concurrency ~/ isolates + (i < concurrency % isolates ? 1 : 0), duration)),
  ]);
  return _Load(
    [for (final part in parts) ...part.latencies]..sort(),
    parts.fold(0, (sum, part) => sum + part.errors),
    parts.map((part) => part.elapsed).reduce((a, b) => a > b ? a : b),
  );
}

/// Sends requests to [url] from [concurrency] clients for the [duration].
Future<_Load> _load(Uri url, int concurrency, Duration duration) async {
  final client = HttpClient()..maxConnectionsPerHost = concurrency;
  final latencies = <int>[];
  var errors = 0;
  final clock = Stopwatch()..start();
  Future<void> worker() async {
    final each = Stopwatch();
    while (clock.elapsed < duration) {
      each
        ..reset()
        ..start();
      final request = await client.getUrl(url);
      final response = await request.close();
      await response.drain<void>();
      latencies.add(each.elapsedMicroseconds);
      if (response.statusCode != 200) errors++;
    }
  }

  await Future.wait([for (var i = 0; i < concurrency; i++) worker()]);
  clock.stop();
  client.close(force: true);
  return _Load(latencies..sort(), errors, clock.elapsed);
}

/// Reads the resident memory of the process [pid] each 500 milliseconds, and keeps the largest value.
final class _MemorySampler {
  _MemorySampler(this.pid);

  /// The process of the server.
  final int pid;

  /// The largest resident memory of one process, in bytes.
  int peakBytes = 0;

  /// The largest sum of the resident memory of all processes of the server, in bytes.
  int peakTotalBytes = 0;

  /// The timer of the samples, or `null` before [start].
  Timer? _timer;

  /// The last sample. [stop] waits for it.
  Future<void> _last = Future.value();

  /// Starts to read the memory each 500 milliseconds.
  void start() => _timer = Timer.periodic(const Duration(milliseconds: 500), (_) => _last = _sample());

  /// Stops the timer, and reads the memory one more time.
  Future<void> stop() async {
    _timer?.cancel();
    await _last;
    await _sample();
  }

  /// Reads the memory of the server, and keeps the largest value.
  Future<void> _sample() async {
    final sizes = await _residentBytes(pid);
    if (sizes == null) return;
    if (sizes.largest > peakBytes) peakBytes = sizes.largest;
    if (sizes.total > peakTotalBytes) peakTotalBytes = sizes.total;
  }
}

/// The processes on the machine: the parent and the resident memory in bytes of each process id.
///
/// A tool that chooses the version of Dart can start the VM as a child of the `dart` process. Thus the benchmark
/// examines the process [pid] and all its descendants.
Future<Map<int, ({int parent, int bytes})>> _processes() async {
  final processes = <int, ({int parent, int bytes})>{};
  if (Platform.isWindows) {
    final result = await Process.run('powershell', [
      '-NoProfile',
      '-Command',
      r'Get-CimInstance Win32_Process | ForEach-Object { "$($_.ProcessId) $($_.ParentProcessId) $($_.WorkingSetSize)" }',
    ]);
    for (final line in '${result.stdout}'.split('\n')) {
      if (line.trim().split(' ') case [final id, final parent, final bytes]) {
        processes[int.parse(id)] = (parent: int.parse(parent), bytes: int.tryParse(bytes) ?? 0);
      }
    }
  } else {
    final result = await Process.run('ps', ['-A', '-o', 'pid=,ppid=,rss=']);
    for (final line in '${result.stdout}'.split('\n')) {
      if (line.trim().split(RegExp(r'\s+')) case [final id, final parent, final kibibytes]) {
        processes[int.parse(id)] = (parent: int.parse(parent), bytes: int.parse(kibibytes) * 1024);
      }
    }
  }
  return processes;
}

/// The process [pid] and all its descendants.
Set<int> _tree(int pid, Map<int, ({int parent, int bytes})> processes) {
  final tree = {pid};
  for (var grew = true; grew;) {
    final children = [
      for (final MapEntry(:key, :value) in processes.entries)
        if (tree.contains(value.parent)) key,
    ];
    grew = tree.length < (tree..addAll(children)).length;
  }
  return tree;
}

/// The largest resident memory of one process of [pid] and its descendants, and the sum of all, in bytes, or
/// `null`.
Future<({int largest, int total})?> _residentBytes(int pid) async {
  final processes = await _processes();
  final sizes = [for (final id in _tree(pid, processes)) ?processes[id]?.bytes];
  if (sizes.isEmpty) return null;
  return (largest: sizes.reduce((a, b) => a > b ? a : b), total: sizes.reduce((a, b) => a + b));
}

/// Stops the process [pid] and all its descendants.
Future<void> _stop(Process server) async {
  if (Platform.isWindows) {
    await Process.run('taskkill', ['/PID', '${server.pid}', '/T', '/F']);
  } else {
    for (final id in _tree(server.pid, await _processes())) {
      Process.killPid(id);
    }
  }
  await server.exitCode;
}

/// The cost of the trace of one request.
final class _TraceCost {
  _TraceCost(this.steps, this.recordMicroseconds, this.handleMicroseconds);

  /// The number of steps in the trace of GetProduct.
  final int steps;

  /// The time to record the steps and finish the trace, in microseconds.
  final double recordMicroseconds;

  /// The median time of `App.handle` for GetProduct in this process, with no network, in microseconds.
  final int handleMicroseconds;
}

/// Measures the cost to record the steps of one GetProduct trace, in this process.
///
/// The engine has no switch that stops the trace. Thus the benchmark records the steps of a real trace again, with
/// a new recorder, and measures that time.
Future<_TraceCost> _traceCost() async {
  final root = (await localRoot()).valueOrNull!;
  final app = buildShopApp(
    root,
    auth: StaffAuthenticator.local(),
    observability: Observability(logs: LogPolicy.json(write: (_) {})),
  ).valueOrNull!;
  RawRequest request() => RawRequest(
    method: HttpMethod.get,
    uri: Uri.parse('http://localhost/products/prd_1'),
    headers: const Headers.empty(),
    body: RequestBody.empty(),
    meta: const RequestMeta(requestId: RequestId('req_benchmark'), source: 'benchmark'),
  );
  final handles = <int>[];
  late DecisionTrace trace;
  for (var i = 0; i < 20000; i++) {
    final clock = Stopwatch()..start();
    final handled = await app.handle(request());
    if (i >= 10000) handles.add(clock.elapsedMicroseconds);
    trace = handled.trace;
  }
  handles.sort();

  const rounds = 200000;
  for (var i = 0; i < rounds ~/ 10; i++) {
    _replay(trace);
  }
  final clock = Stopwatch()..start();
  for (var i = 0; i < rounds; i++) {
    _replay(trace);
  }
  return _TraceCost(trace.steps.length, clock.elapsedMicroseconds / rounds, handles[handles.length ~/ 2]);
}

/// Records each step of [trace] with a new recorder, and finishes the trace.
DecisionTrace _replay(DecisionTrace trace) {
  final recorder = TraceRecorder(requestId: trace.requestId);
  for (final step in trace.steps) {
    switch (step) {
      case NodeVisited(:final node, :final answer, :final took, :final issues):
        recorder.visit(node, answer, took: took, issues: issues);
      case NoteRecorded(:final key, :final value):
        recorder.note(key, value);
      case InterceptorRan(:final at, :final name, :final swappedRoot, :final calledNext):
        recorder.interceptor(name, at, swappedRoot: swappedRoot, calledNext: calledNext);
      case WorkEvent(:final kind, :final workId, :final issues):
        recorder.work(kind, workId: workId, issues: issues);
      case OutboundCall():
        recorder.outbound(step);
      case SafetyNet():
        break;
    }
  }
  return recorder.finish(status: trace.status, terminalNode: trace.terminalNode, endpoint: trace.endpoint);
}

/// Writes the results as a Markdown table to the standard output.
void _report(_Options options, _Load load, _MemorySampler memory, _TraceCost trace) {
  final p50 = load.percentile(0.5);
  String ms(int microseconds) => (microseconds / 1000).toStringAsFixed(2);
  String percent(double part, int whole) => '${(part / whole * 100).toStringAsFixed(2)} %';
  stdout
    ..writeln()
    ..writeln('| Measure | Value |')
    ..writeln('|---|---|')
    ..writeln('| Machine | ${Platform.operatingSystem}, ${Platform.numberOfProcessors} logical processors |')
    ..writeln('| Dart | ${Platform.version.split(' ').first} (JIT, `dart ${options.script}`) |')
    ..writeln('| Workers | ${options.script.contains('cadence_server') ? options.workers : 'one isolate'} |')
    ..writeln(
      '| Load | ${options.concurrency} clients in ${options.clients} isolates for ${options.seconds} s, after '
      '${options.warmup} s of warm-up |',
    )
    ..writeln('| Requests | ${load.latencies.length} (${load.errors} not `200`) |')
    ..writeln('| Requests per second | ${load.perSecond.toStringAsFixed(0)} |')
    ..writeln('| p50 latency | ${ms(p50)} ms |')
    ..writeln('| p99 latency | ${ms(load.percentile(0.99))} ms |')
    ..writeln('| Maximum latency | ${ms(load.latencies.last)} ms |')
    ..writeln('| Peak RSS of the largest process | ${(memory.peakBytes / (1024 * 1024)).toStringAsFixed(1)} MiB |')
    ..writeln('| Peak RSS of all processes | ${(memory.peakTotalBytes / (1024 * 1024)).toStringAsFixed(1)} MiB |')
    ..writeln('| `App.handle` p50, in process | ${trace.handleMicroseconds} µs |')
    ..writeln('| Trace steps of GetProduct | ${trace.steps} |')
    ..writeln('| Trace recording per request | ${trace.recordMicroseconds.toStringAsFixed(2)} µs |')
    ..writeln('| Trace cost / p50 latency | ${percent(trace.recordMicroseconds, p50)} (budget: under 2 %) |')
    ..writeln('| Trace cost / `App.handle` p50 | ${percent(trace.recordMicroseconds, trace.handleMicroseconds)} |');
}
