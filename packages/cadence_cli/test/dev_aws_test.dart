@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';

/// Whether this machine has `docker` and the image of the AWS Emulator.
final bool hasEmulator = () {
  try {
    return Process.runSync('docker', ['image', 'inspect', DevAws.image]).exitCode == 0;
  } on ProcessException {
    return false;
  }
}();

Future<List<String>> awsContainers() async {
  final listed = await Process.run('docker', ['ps', '--quiet', '--filter', 'label=cadence.dev=aws']);
  return (listed.stdout as String).split('\n').where((line) => line.trim().isNotEmpty).toList();
}

/// A service that only records its stop.
final class FakeService implements DevService {
  FakeService(this.title, this.environment);

  @override
  final String title;

  @override
  final Map<String, String> environment;

  var stopped = false;

  @override
  String get description => '$title is here.';

  @override
  Future<void> stop() async => stopped = true;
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

  test('the runner gets the variables of each service, and each container is removed after', () async {
    final postgres = FakeService('Postgres', {'DATABASE_URL': 'postgresql://db'});
    final aws = FakeService('the AWS Emulator', {'AWS_ENDPOINT_URL': 'https://127.0.0.1:1'});
    final runner = FakeAppRunner(const Pass(<String, Object?>{}));
    final code = await dev(
      CadenceConfig.parse(shop).valueOrNull!,
      directory: dir,
      runner: runner,
      err: err,
      services: {'aws', 'postgres'},
      startPostgres: () async => Pass(postgres),
      startAws: () async => Pass(aws),
    );
    expect(code, exitOk);
    expect(runner.environments.single, {'DATABASE_URL': 'postgresql://db', 'AWS_ENDPOINT_URL': 'https://127.0.0.1:1'});
    expect((postgres.stopped, aws.stopped), (true, true));
    expect(err.toString(), contains('the container of the AWS Emulator is removed'));
  });

  test('if the emulator does not start, the runner does not start and Postgres is removed', () async {
    final postgres = FakeService('Postgres', const {});
    final runner = FakeAppRunner(const Pass(<String, Object?>{}));
    final code = await dev(
      CadenceConfig.parse(shop).valueOrNull!,
      directory: dir,
      runner: runner,
      err: err,
      services: {'postgres', 'aws'},
      startPostgres: () async => Pass(postgres),
      startAws: () async => Fail(Issues.of(Issue(const Unavailable(), hint: const Because('no image')))),
    );
    expect(code, exitProblem);
    expect(runner.runs, isEmpty);
    expect(postgres.stopped, isTrue);
    expect(err.toString(), allOf(contains('did not start aws'), contains('no image')));
  });

  test('a start with no container runtime gives Unavailable with the reason', () async {
    final started = await DevAws.start(runtimes: ['cadence-no-such-runtime']);
    expect((started.issuesOrNull!.single.hint! as Because).reason, contains('Install Docker or Podman'));
  });

  test(
    '--with aws gives the runner a healthy emulator with its credentials, and removes it after',
    skip: hasEmulator ? null : 'This test needs Docker and the image ${DevAws.image}.',
    () async {
      late final FakeAppRunner runner;
      var health = '';
      runner = FakeAppRunner(
        const Pass(<String, Object?>{}),
        onServe: () async {
          final environment = runner.environments.single;
          final http = HttpClient(context: SecurityContext()..setTrustedCertificates(environment['AWS_CA_BUNDLE']!));
          try {
            final request = await http.getUrl(Uri.parse('${environment['AWS_ENDPOINT_URL']}/__admin/health'));
            health = await utf8.decodeStream(await request.close());
          } finally {
            http.close(force: true);
          }
        },
      );
      expect(await runCli(['dev', '--with', 'aws'], directory: dir, err: err, runner: runner), exitOk);
      final environment = runner.environments.single;
      expect(health.trim(), 'ok');
      expect(Uri.parse(environment['AWS_ENDPOINT_URL']!).host, '127.0.0.1');
      expect(environment['AWS_ACCESS_KEY_ID'], startsWith('EMULATOR'));
      expect(environment['AWS_REGION'], 'us-east-1');
      expect(await awsContainers(), isEmpty);
      expect(File(environment['AWS_CA_BUNDLE']!).existsSync(), isFalse);
    },
  );
}
