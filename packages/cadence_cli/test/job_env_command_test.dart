import 'dart:io';
import 'dart:math';

import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/job_env_command.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/aws_emulator.dart';
import 'support/fake_app_runner.dart';

const keys = {'AWS_ACCESS_KEY_ID': 'a', 'AWS_SECRET_ACCESS_KEY': 'b'};

/// Makes the queue `<prefix>-default<end>` and its dead letter queue, with three dead jobs. Gives the two URLs.
Future<(String, String)> _deadJobs(SqsClient sqs, String prefix, {String end = ''}) async {
  Future<String> create(String name) async {
    await sqs('CreateQueue', {'QueueName': name});
    return (await sqs.queueUrl(name)).valueOrNull!;
  }

  final queue = await create('$prefix-default$end');
  final dead = await create('$prefix-default-dead$end');
  await sqs.send(dead, '{"jobId":"job_1","name":"SendReceipt"}');
  await sqs.send(dead, '{"jobId":"job_2","name":"SendReceipt"}');
  await sqs.send(dead, '{"jobId":"job_3","name":"SendReceipt"}');
  return (queue, dead);
}

void main() {
  late Directory dir;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_cli_');
    await File('${dir.path}/cadence.yaml').writeAsString(
      '$shop\nenvironments:\n  prod: { queues: shop-prod, region: ap-southeast-2 }\n  dev: { queues: shop, suffix: dev, region: ap-southeast-2 }\n  bare: { region: ap-southeast-2 }\n',
    );
    out = StringBuffer();
    err = StringBuffer();
  });
  tearDown(() => dir.delete(recursive: true));

  for (final arguments in [
    ['job'],
    ['job', 'retry', 'job_1'],
    ['job', 'retry', '--env', 'prod'],
    ['job', 'retry', 'job_1', '--env', 'prod', '--reason', 'no'],
    ['job', 'discard', 'job_1', '--env', 'prod'],
    ['job', 'discard', 'job_1', '--env', 'prod', '--reason', ' '],
    ['job', 'enqueue', 'Job', '--env', 'prod'],
  ]) {
    test('${arguments.join(' ')} gives 64', () async {
      expect(await runCli(arguments, directory: dir, out: out, err: err), exitUsage);
    });
  }

  test('parse reads a discard with its reason', () {
    final discard = JobEnvOptions.tryParse(['discard', 'job_1', '--reason', 'a bad input', '--env', 'prod'])!;
    expect((discard.action, discard.jobId, discard.reason), ('discard', 'job_1', 'a bad input'));
  });

  test('enqueue takes --input, and the old option --json still works for one version with a hint', () async {
    final input = ['job', 'enqueue', 'Job', '--input', '{}', '--env', 'qa'];
    expect(await runCli(input, directory: dir, out: out, err: err, environment: keys), exitConfig);
    expect(err.toString(), isNot(contains('--json')));
    err.clear();
    final json = ['job', 'enqueue', 'Job', '--json', '{}', '--env', 'qa'];
    expect(await runCli(json, directory: dir, out: out, err: err, environment: keys), exitConfig);
    expect(
      err.toString().split('\n').first,
      'cadence: cadence job enqueue --json is now cadence job enqueue --input. The old spelling works for one more '
      'version only.',
    );
    expect(err.toString(), contains('the environment qa has no queues'));
  });

  test('the queues of an environment are its prefix and its suffix, in its region', () async {
    final config = (await loadCadenceConfig(directory: dir)).valueOrNull!;
    final (client, prefix) = environmentQueues(config, 'prod', environment: keys).valueOrNull!;
    expect((client.endpoint.host, prefix), ('sqs.ap-southeast-2.amazonaws.com', (prefix: 'shop-prod', suffix: '')));
    expect(environmentQueues(config, 'dev', environment: keys).valueOrNull!.$2, (prefix: 'shop', suffix: 'dev'));
    expect(environmentQueues(config, 'bare', environment: keys), isFail(hasIssue(code: 'cadence.required')));
    expect(
      await runCli(['job', 'retry', 'job_1', '--env', 'qa'], directory: dir, out: out, err: err, environment: keys),
      exitConfig,
    );
    expect(err.toString(), contains('the environment qa has no queues'));
  });

  group('on the AWS Emulator', skip: noEmulator, () {
    useEmulator();

    for (final suffix in ['', 'dev']) {
      test(
        'retry sends a dead job to its queue again, and discard deletes one, with the suffix "$suffix"',
        () async {
          final sqs = SqsClient.fromEnvironment(environment: emulator).valueOrNull!;
          final prefix = 'shop${Random().nextInt(1 << 30)}';
          final (queue, dead) = await _deadJobs(sqs, prefix, end: suffix.isEmpty ? '' : '-$suffix');
          final setting = suffix.isEmpty ? '' : ', suffix: $suffix';
          await File(
            '${dir.path}/cadence.yaml',
          ).writeAsString('$shop\nenvironments:\n  qa: { queues: $prefix$setting, region: us-east-1 }\n');
          Future<int> run(List<String> arguments) =>
              runCli(['job', ...arguments, '--env', 'qa'], directory: dir, out: out, err: err, environment: emulator);

          expect(await run(['retry', 'job_2']), exitOk, reason: '$err');
          expect(await run(['discard', 'job_3', '--reason', 'the input was wrong']), exitOk, reason: '$err');
          expect(await run(['retry', 'job_9']), exitProblem);
          expect(out.toString(), contains('Reason: the input was wrong'));
          expect(err.toString(), contains('has the job job_9'));

          final queued = (await sqs.receive(queue)).valueOrNull!;
          expect(queued.map((message) => message.body), ['{"jobId":"job_2","name":"SendReceipt"}']);
          final left = (await sqs.receive(dead)).valueOrNull!;
          expect(left.map((message) => message.body), ['{"jobId":"job_1","name":"SendReceipt"}']);
          await sqs('DeleteQueue', {'QueueUrl': queue});
          await sqs('DeleteQueue', {'QueueUrl': dead});
          sqs.close();
        },
      );
    }
  });
}
