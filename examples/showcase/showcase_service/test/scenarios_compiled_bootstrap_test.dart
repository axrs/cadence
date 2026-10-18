/// Runs the showcase scenarios through a compiled bootstrap and `MkRuntimeApiServer`.
///
/// The environment variable `CADENCE_BOOTSTRAP` selects the target:
///
/// - `host`: compile the bootstrap for this host, and run the binary directly.
/// - `linux-arm64`: compile the bootstrap for Linux on arm64, and run the binary in a `debian:bookworm-slim`
///   container. This target needs Docker.
///
/// Without the variable, the test is skipped. For example:
///
/// ```sh
/// CADENCE_BOOTSTRAP=host dart test test/scenarios_compiled_bootstrap_test.dart
/// ```
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/scenario_runner.dart';

void main() {
  final target = Platform.environment['CADENCE_BOOTSTRAP'];
  if (target == null) {
    test('the compiled bootstrap', () {}, skip: 'Set CADENCE_BOOTSTRAP to host or linux-arm64.');
    return;
  }
  runShowcaseScenarios('the compiled bootstrap ($target)', () => _CompiledBootstrapAdapter(target));
}

/// Sends each request as an event of API Gateway v2 to a compiled bootstrap.
///
/// The bootstrap serves its own showcase app. Thus the adapter does not use the app of [start].
final class _CompiledBootstrapAdapter implements AdapterUnderTest {
  _CompiledBootstrapAdapter(this.target);

  /// `host` or `linux-arm64`.
  final String target;

  final _server = MkRuntimeApiServer();
  final _errors = StringBuffer();
  Process? _process;

  bool get _arm64 => target == 'linux-arm64';

  @override
  Set<String> get transportHeaders => const {'strict-transport-security'};

  @override
  Future<void> start(App<Object?, Object?> app) async {
    final binary = await _compile();
    switch (await _server.start()) {
      case Pass():
        break;
      case Fail(:final issues):
        fail('The Runtime API did not open: ${issues.map((issue) => issue.code).toList()}');
    }
    final api = _server.api!;
    final process = _arm64
        ? await Process.start('docker', [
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
        : await Process.start(binary, const [], environment: {'AWS_LAMBDA_RUNTIME_API': api});
    _process = process;
    process.stdout.drain<void>().ignore();
    process.stderr.transform(utf8.decoder).listen(_errors.write);
  }

  @override
  Future<RawResponse> send(RawRequest request) async {
    final event = await MkEvents.eventOf(request, MkEventKind.apiGatewayV2);
    final id = _server.enqueue(event, timeout: const Duration(seconds: 30));
    return switch (await _server.result(id, timeout: const Duration(minutes: 1))) {
      Pass(value: MkInvocationResult(:final Map<String, Object?> payload)) => responseOf(
        payload,
        listHeaders: const {'vary'},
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
    final process = _process;
    if (process == null) return;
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
      'test/bootstrap/showcase_bootstrap.dart',
      '-o',
      output,
    ]);
    if (result.exitCode != 0) fail('The bootstrap did not compile:\n${result.stdout}\n${result.stderr}');
    return File(output).absolute.path;
  }
}
