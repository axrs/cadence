@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/job_enqueue_command.dart';
import 'package:cadence_cli/src/job_env_command.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/aws_emulator.dart';
import 'support/fake_app_runner.dart';

/// A client that cannot connect. The tests that use it never send.
SqsClient offline() => SqsClient(
  signer: const SigV4(
    AwsCredentials(accessKeyId: 'a', secretAccessKey: 'b'),
    region: 'us-east-1',
    service: 'sqs',
  ),
  endpoint: Uri.parse('http://127.0.0.1:9/'),
);

void main() {
  late Directory dir;
  late StringBuffer out;
  late StringBuffer err;
  final config = parseCadenceConfig(shop).valueOrNull!;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_cli_');
    out = StringBuffer();
    err = StringBuffer();
  });
  tearDown(() => dir.delete(recursive: true));

  Future<int> enqueue(
    AppRunner runner, {
    SqsClient? client,
    String prefix = 'shop',
    String job = 'SendReceipt',
    Directory? directory,
  }) => enqueueJob(
    config,
    job: job,
    input: '{"orderId":"ord_1"}',
    environment: 'qa',
    client: client ?? offline(),
    prefix: prefix,
    directory: directory ?? dir,
    runner: runner,
    out: out,
    err: err,
  );

  test('enqueue needs the input and an environment', () {
    expect(JobEnvOptions.tryParse(['enqueue', 'SendReceipt', '--env', 'qa']), isNull);
    expect(JobEnvOptions.tryParse(['enqueue', 'SendReceipt', '--input', '{}']), isNull);
    expect(JobEnvOptions.tryParse(['retry', 'job_1', '--input', '{}', '--env', 'qa']), isNull);
    final options = JobEnvOptions.tryParse(['enqueue', 'SendReceipt', '--input', '{"a":1}', '--env', 'qa'])!;
    expect((options.action, options.jobId, options.input), ('enqueue', 'SendReceipt', '{"a":1}'));
  });

  test('the name of a queue has only the characters that SQS accepts, as in the templates', () {
    expect(sqsQueueName('shop-prod', 'mail'), 'shop-prod-mail');
    expect(sqsQueueName('shop-prod', 'cadence.outbox'), 'shop-prod-cadence-outbox');
    expect(sqsQueueName('shop-prod', 'mail_low'), 'shop-prod-mail_low');
    expect(sqsQueueName('shop', 'cadence.outbox', suffix: 'dev'), 'shop-cadence-outbox-dev');
  });

  test('the runner checks the input of the job with its contract, after the tooling root builds the app', () {
    final source = enqueueRunnerSource(config, r'Send$Receipt', r'{"note":"$x"}');
    expect(source, contains(r"const name = 'Send\$Receipt';".replaceAll("'", '"')));
    expect(source, contains('job.incoming.parse(data)'));
    expect(source, contains('Direction.effect'));
  });

  test('a refused input or a build with issues does not send the job', () async {
    final refused = FakeAppRunner(
      const Pass({
        'issues': <Object?>[],
        'refused': [
          {'code': 'cadence.required', 'pointer': '/orderId', 'reason': 'orderId is missing'},
        ],
      }),
    );
    expect(await enqueue(refused), exitProblem);
    expect(err.toString(), allOf(contains('was not enqueued'), contains('cadence.required at /orderId')));
    final broken = FakeAppRunner(
      const Pass({
        'issues': [
          {'code': 'cadence.required', 'pointer': '/settings/auth'},
        ],
      }),
    );
    expect(await enqueue(broken), exitProblem);
    expect(err.toString(), contains('App.build found 1 issue(s)'));
  });

  test('a job that the example shop does not have is refused by the real runner', tags: 'e2e', () async {
    expect(
      await enqueue(const DartAppRunner(), job: 'NoSuchJob', directory: shopDirectory),
      exitProblem,
      reason: '$err',
    );
    expect(err.toString(), contains('The app has no job NoSuchJob. Its queued jobs are: none.'));
  }, skip: shopDirectory.existsSync() ? null : 'the example shop is missing');

  group('on the AWS Emulator', skip: noEmulator, () {
    useEmulator();

    test(
      'a checked job goes to the queue <prefix>-<queue> as an SQS job message, on the AWS Emulator',
      () async {
        final sqs = SqsClient.fromEnvironment(environment: emulator).valueOrNull!;
        final prefix = 'shop${Random().nextInt(1 << 30)}';
        await sqs('CreateQueue', {'QueueName': '$prefix-mail'});
        final url = (await sqs.queueUrl('$prefix-mail')).valueOrNull!;
        final runner = FakeAppRunner(
          const Pass({
            'issues': <Object?>[],
            'job': {
              'name': 'SendReceipt',
              'queue': 'mail',
              'input': {'orderId': 'ord_1'},
            },
          }),
        );
        expect(
          await enqueue(runner, client: sqs, prefix: prefix),
          exitOk,
          reason: '$err',
        );
        expect(await enqueue(runner, client: sqs, prefix: '$prefix-missing'), exitProblem);
        expect(err.toString(), contains('did not take the job'));
        final message = (await sqs.receive(url)).valueOrNull!.single;
        final body = jsonDecode(message.body) as Map<String, Object?>;
        expect(
          body,
          allOf(
            containsPair('name', 'SendReceipt'),
            containsPair('queue', 'mail'),
            containsPair('input', {'orderId': 'ord_1'}),
          ),
        );
        expect(body['jobId'], startsWith('job_cli_'));
        expect(out.toString(), contains('with the id ${body['jobId']}'));
        await sqs('DeleteQueue', {'QueueUrl': url});
        sqs.close();
      },
    );
  });
}
