/// The conformance adapter of a compiled bootstrap of AWS Lambda.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart' show printOnFailure;

import 'fake_runtime_api_server.dart';
import 'lambda_adapters.dart';
import 'mk_events.dart';

/// Sends each request as an event of API Gateway v2 to a compiled bootstrap.
///
/// The adapter compiles the Dart file [bootstrap] with `dart compile exe`, and runs the binary against a
/// `FakeRuntimeApiServer`. The bootstrap serves its own app. Thus the adapter does not use the app of [start].
///
/// The [target] is one of these:
///
/// - `host`: compile the bootstrap for this host, and run the binary directly.
/// - `linux-arm64`: compile the bootstrap for Linux on arm64, and run the binary in a `debian:bookworm-slim`
///   container for `linux/arm64`. This target needs Docker.
///
/// The response headers in [listHeaders] can come as one line with commas. The adapter splits them again.
final class CompiledBootstrapAdapter implements AdapterUnderTest {
  /// Makes the adapter for the [target], with the Dart file [bootstrap], relative to the package.
  CompiledBootstrapAdapter(this.target, {required this.bootstrap, this.listHeaders = conformanceListHeaders});

  /// `host` or `linux-arm64`.
  final String target;

  /// The Dart file of the bootstrap, for example `test/bootstrap/conformance_bootstrap.dart`.
  final String bootstrap;

  /// The response headers that can come as one line with commas.
  final Set<String> listHeaders;

  final _server = FakeRuntimeApiServer();
  final _errors = StringBuffer();
  final _process = Completer<Process>();

  bool get _arm64 => target == 'linux-arm64';

  @override
  Set<String> get transportHeaders => const {'strict-transport-security'};

  @override
  Future<void> start(App<Object?, Object?> app) async {
    final binary = await _compile();
    await _openApi();
    final process = await _launch(binary, _server.api!);
    _process.complete(process);
    process.stdout.drain<void>().ignore();
    process.stderr.transform(utf8.decoder).listen(_errors.write);
  }

  /// Opens the Runtime API of the fake server. If it does not open, the test fails.
  Future<void> _openApi() async {
    if (await _server.start() case Fail(:final issues)) {
      fail('The Runtime API did not open: ${issues.map((issue) => issue.code).toList()}');
    }
  }

  /// Runs the [binary] with the Runtime API at [api]: on this host, or in a container of Linux on arm64.
  Future<Process> _launch(String binary, String api) => _arm64
      ? Process.start('docker', [
          'run',
          '--rm',
          '--platform',
          'linux/arm64',
          '--add-host',
          'host.docker.internal:host-gateway',
          '-e',
          'AWS_LAMBDA_RUNTIME_API=host.docker.internal:${api.split(':').last}',
          '-v',
          '${File(binary).parent.absolute.path}:/var/task',
          'debian:bookworm-slim',
          '/var/task/bootstrap',
        ])
      : Process.start(binary, const [], environment: {'AWS_LAMBDA_RUNTIME_API': api});

  @override
  Future<RawResponse> send(RawRequest request) async {
    final event = await MkEvents.eventOf(.apiGatewayV2, request);
    final id = _server.enqueue(event, timeout: const Duration(seconds: 30));
    return switch (await _server.result(id, timeout: const Duration(minutes: 1))) {
      Pass(value: MkInvocationResult(:final Map<String, Object?> payload)) => responseOf(
        payload,
        listHeaders: listHeaders,
      ),
      Pass(:final value) => fail('The bootstrap gave no response: $value\n$_errors'),
      Fail(:final issues) => fail(
        'The bootstrap gave no answer: ${issues.map((issue) => issue.code).toList()}\n$_errors',
      ),
    };
  }

  @override
  Future<void> stop() async {
    await _server.stop();
    if (!_process.isCompleted) return;
    final process = await _process.future;
    // The bootstrap stops after a failed `next`. Kill it if it does not stop.
    final code = await process.exitCode.timeout(
      const Duration(seconds: 30),
      onTimeout: () {
        process.kill();
        return -1;
      },
    );
    if (code != 0 && code != 1) printOnFailure('The bootstrap stopped with $code.\n$_errors');
  }

  /// Compiles the bootstrap into `build/bootstrap/`, and gives the path of the binary.
  Future<String> _compile() async {
    final name = _arm64 ? 'bootstrap' : (Platform.isWindows ? 'bootstrap.exe' : 'bootstrap');
    final output = 'build/bootstrap/$target/$name';
    await Directory('build/bootstrap/$target').create(recursive: true);
    final result = await Process.run(Platform.resolvedExecutable, [
      'compile',
      'exe',
      if (_arm64) ...['--target-os', 'linux', '--target-arch', 'arm64'],
      bootstrap,
      '-o',
      output,
    ]);
    if (result.exitCode != 0) fail('The bootstrap did not compile:\n${result.stdout}\n${result.stderr}');
    return File(output).absolute.path;
  }
}
