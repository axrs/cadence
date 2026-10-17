@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';

/// Whether this machine has `docker`.
final bool hasDocker = () {
  try {
    return Process.runSync('docker', ['version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}();

Future<List<String>> devContainers() async {
  final listed = await Process.run('docker', ['ps', '--quiet', '--filter', 'label=cadence.dev=postgres']);
  return (listed.stdout as String).split('\n').where((line) => line.trim().isNotEmpty).toList();
}

void main() {
  late Directory dir;
  late StringBuffer err;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_cli_');
    await File('${dir.path}/cadence.yaml').writeAsString(shop);
    err = StringBuffer();
  });
  tearDown(() => dir.delete(recursive: true));

  test('--with takes only postgres and aws, and needs a value', () async {
    for (final arguments in [
      ['dev', '--with', 'mysql'],
      ['dev', '--with', 'postgres,localstack'],
      ['dev', '--with', 'aws,s3'],
      ['dev', '--with'],
      ['dev', '--with', 'postgres', '--with', 'postgres'],
    ]) {
      final runner = FakeAppRunner(const Pass(<String, Object?>{}));
      expect(
        await runCli(arguments, directory: dir, err: err, runner: runner),
        exitUsage,
        reason: '$arguments',
      );
      expect(runner.runs, isEmpty);
    }
  });

  test('if Postgres does not start, the runner does not start and the exit code is 1', () async {
    final runner = FakeAppRunner(const Pass(<String, Object?>{}));
    final config = CadenceConfig.parse(shop).valueOrNull!;
    final code = await dev(
      config,
      directory: dir,
      runner: runner,
      err: err,
      services: {'postgres'},
      startPostgres: () async => Fail(Issues.of(Issue(const Unavailable(), hint: const Because('no runtime')))),
    );
    expect(code, exitProblem);
    expect(runner.runs, isEmpty);
    expect(err.toString(), allOf(contains('did not start postgres'), contains('no runtime')));
  });

  test('without --with, the runner gets no DATABASE_URL', () async {
    final runner = FakeAppRunner(const Pass(<String, Object?>{}));
    expect(await runCli(['dev'], directory: dir, err: err, runner: runner), exitOk);
    expect(runner.environments.single, isEmpty);
  });

  test('a start with no container runtime gives Unavailable with the reason', () async {
    final started = await DevPostgres.start(runtimes: ['cadence-no-such-runtime']);
    final issue = started.issuesOrNull!.single;
    expect(issue.kind, isA<Unavailable>());
    expect((issue.hint! as Because).reason, contains('Install Docker or Podman'));
  });

  test(
    '--with postgres gives the runner a database that accepts connections, and removes it after',
    skip: hasDocker ? null : 'This test needs Docker.',
    () async {
      late final FakeAppRunner runner;
      var running = <String>[];
      runner = FakeAppRunner(
        const Pass(<String, Object?>{}),
        onServe: () async {
          running = await devContainers();
          final url = Uri.parse(runner.environments.single['DATABASE_URL']!);
          final socket = await Socket.connect(url.host, url.port);
          await socket.close();
        },
      );
      expect(await runCli(['dev', '--with', 'postgres'], directory: dir, err: err, runner: runner), exitOk);
      final url = Uri.parse(runner.environments.single['DATABASE_URL']!);
      expect(
        (url.scheme, url.host, url.path, url.userInfo),
        ('postgresql', '127.0.0.1', '/postgres', 'postgres:cadence'),
      );
      expect(running, hasLength(1));
      expect(await devContainers(), isEmpty);
      expect(err.toString(), contains('the container of Postgres is removed'));
    },
  );
}
