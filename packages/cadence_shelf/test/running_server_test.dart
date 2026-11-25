import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// Starts the app with `startShelf` on a free port of the loopback address.
final class ShelfServerUnderTest implements ServerUnderTest {
  CadenceShelfServer? _server;

  @override
  Future<Checked<int>> start(App<Object?, Object?> app, ServerStart options) async {
    final started = await startShelf(
      () async => Pass<App<Object?, Object?>>(app),
      host: InternetAddress.loopbackIPv4,
      port: 0,
      timeouts: options.timeouts,
      jobs: options.jobs,
      relay: options.relay,
      out: options.out,
      err: options.err,
    );
    _server = started.valueOrNull;
    return started.map((server) => server.port);
  }

  @override
  RunningServer get running => _server!;

  @override
  JobWorkers<Object?, Object?>? get jobs => _server?.jobs;

  @override
  RelayWorker<Object?, Object?>? get relay => _server?.relay;

  @override
  Future<void> close() async => _server?.close();
}

void main() {
  runServerConformance('startShelf', ShelfServerUnderTest.new);

  test(
    'serveShelf stops on SIGTERM and exits with 0',
    () async {
      final process = await Process.start(Platform.resolvedExecutable, ['test/fixtures/serve_ok.dart']);
      addTearDown(process.kill);
      final lines = process.stdout.transform(utf8.decoder).transform(const LineSplitter()).asBroadcastStream();
      await lines.firstWhere((line) => line.startsWith('Listening on ')).timeout(const Duration(seconds: 60));
      final stopped = lines.firstWhere((line) => line == 'Stopped.');
      process.kill(.sigterm);
      await stopped.timeout(const Duration(seconds: 30));
      expect(await process.exitCode.timeout(const Duration(seconds: 30)), 0);
    },
    skip: Platform.isWindows ? 'Windows has no SIGTERM' : false,
  );
}
