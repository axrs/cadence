/// Compiles the server of the guide to containers, starts it, and checks its health.
///
/// The test is slow, so it runs only if `CADENCE_CONTAINER` has one of these values:
///
/// - `host`: build the server for this host with `dart build cli`, and run the program.
/// - `docker`: build the image of `container/Dockerfile` from the root of the repository, and run a container with a
///   read-only file system, no capabilities and no new privileges, as the guide does.
///
/// ```sh
/// CADENCE_CONTAINER=docker dart test test/runtimes_container_test.dart
/// ```
@Timeout(Duration(minutes: 5))
library;

import 'dart:io';

import 'package:test/test.dart';

void main() {
  final target = Platform.environment['CADENCE_CONTAINER'];
  if (target != 'host' && target != 'docker') {
    test('the container', () {}, skip: 'Set CADENCE_CONTAINER to host or docker.');
    return;
  }

  test('the compiled server answers its health check ($target)', () async {
    final folder = await Directory.systemTemp.createTemp('notes_container');
    final docker = target == 'docker';
    final port = await _freePort();
    final Process server;
    if (docker) {
      final root = Directory.current.parent.parent.path;
      await _run('docker', [
        'build',
        '-q',
        '-f',
        File('container/Dockerfile').absolute.path,
        '-t',
        'notes-test',
        root,
      ]);
      server = await Process.start('docker', [
        'run',
        '--rm',
        '--name',
        'notes-test',
        '--read-only',
        '--cap-drop=ALL',
        '--security-opt=no-new-privileges',
        '-p',
        '$port:8080',
        'notes-test',
      ]);
    } else {
      await _run('dart', ['build', 'cli', '--target', 'bin/notes_server.dart', '--output', folder.path]);
      final program = '${folder.path}/bundle/bin/notes_server${Platform.isWindows ? '.exe' : ''}';
      server = await Process.start(program, [], environment: {'HOST': '127.0.0.1', 'PORT': '$port'});
    }
    addTearDown(() async {
      if (docker) await Process.run('docker', ['rm', '-f', 'notes-test']);
      server.kill();
      await server.exitCode;
      await folder.delete(recursive: true);
    });
    final output = StringBuffer();
    server.stdout.listen((bytes) => output.write(String.fromCharCodes(bytes)));
    server.stderr.listen((bytes) => output.write(String.fromCharCodes(bytes)));

    expect(await _healthy(Uri.parse('http://127.0.0.1:$port/_admin/health')), isTrue, reason: '$output');
    expect(await _status(Uri.parse('http://127.0.0.1:$port/notes/nte_1')), 200);
  });
}

Future<void> _run(String command, List<String> arguments) async {
  final result = await Process.run(command, arguments, runInShell: Platform.isWindows);
  if (result.exitCode != 0) fail('$command ${arguments.join(' ')} failed:\n${result.stdout}\n${result.stderr}');
}

Future<int> _freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}

/// Gives the status of `GET` [url], or `null` if the server does not answer.
Future<int?> _status(Uri url) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
  try {
    final response = await (await client.getUrl(url)).close();
    await response.drain<void>();
    return response.statusCode;
  } on Object {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// Gives `true` when [url] gives `200`, in 30 seconds at most.
Future<bool> _healthy(Uri url) async {
  final end = DateTime.now().add(const Duration(seconds: 30));
  while (DateTime.now().isBefore(end)) {
    if (await _status(url) == 200) return true;
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
  return false;
}
