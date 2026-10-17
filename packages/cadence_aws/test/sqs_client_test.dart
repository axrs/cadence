import 'dart:math';

import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/aws_emulator.dart';

void main() {
  test('fromEnvironment reads the endpoint of SQS, then AWS_ENDPOINT_URL, then the endpoint of AWS', () {
    const keys = {'AWS_ACCESS_KEY_ID': 'a', 'AWS_SECRET_ACCESS_KEY': 'b', 'AWS_REGION': 'eu-west-1'};
    expect(SqsClient.fromEnvironment(keys).valueOrNull?.endpoint, Uri.parse('https://sqs.eu-west-1.amazonaws.com/'));
    expect(
      SqsClient.fromEnvironment({...keys, 'AWS_ENDPOINT_URL': 'https://127.0.0.1:9297'}).valueOrNull?.endpoint,
      Uri.parse('https://127.0.0.1:9297'),
    );
    expect(
      SqsClient.fromEnvironment({...keys, 'AWS_ENDPOINT_URL_SQS': 'http://localhost:4566/'}).valueOrNull?.endpoint,
      Uri.parse('http://localhost:4566/'),
    );
    expect(SqsClient.fromEnvironment(const {}), isFail(hasIssue(code: 'cadence.required')));
  });

  test('a failed connection gives UpstreamFailed', () async {
    final client = SqsClient(
      signer: const SigV4(
        AwsCredentials(accessKeyId: 'a', secretAccessKey: 'b'),
        region: 'us-east-1',
        service: 'sqs',
      ),
      endpoint: Uri.parse('http://127.0.0.1:9/'),
    );
    expect(await client.queueUrl('jobs'), isFail(hasIssue(code: 'cadence.upstream_failed')));
    client.close();
  });

  group('on the AWS Emulator', skip: noEmulator, () {
    late SqsClient client;
    late String url;

    setUp(() async {
      client = emulatorSqs();
      final name = 'cadence-${Random().nextInt(1 << 30)}';
      expect(await client.call('CreateQueue', {'QueueName': name}), isPass());
      url = (await client.queueUrl(name)).valueOrNull!;
    });
    tearDown(() async {
      await client.call('DeleteQueue', {'QueueUrl': url});
      client.close();
    });

    test('a message goes in, comes out with its receive count, and a delete removes it', () async {
      expect(await client.send(url, '{"jobId":"job_1"}'), isPass());
      final first = (await client.receive(url, visibility: const Duration(seconds: 30))).valueOrNull!;
      expect([for (final message in first) (message.body, message.receiveCount)], [('{"jobId":"job_1"}', 1)]);
      expect(await client.receive(url), isPass(isEmpty));
      expect(await client.release(url, first.single.receiptHandle), isPass());
      final again = (await client.receive(url)).valueOrNull!;
      expect(again.single.receiveCount, 2);
      expect(await client.delete(url, again.single.receiptHandle), isPass());
      await client.release(url, again.single.receiptHandle);
      expect(await client.receive(url), isPass(isEmpty));
    });

    test('a queue that does not exist gives UpstreamFailed with the type of the error', () async {
      final missing = await client.queueUrl('cadence-no-such-queue');
      expect(missing, isFail(hasIssue(code: 'cadence.upstream_failed')));
      expect('${(missing.issuesOrNull!.single.kind as UpstreamFailed).cause}', contains('QueueDoesNotExist'));
    });
  });
}
