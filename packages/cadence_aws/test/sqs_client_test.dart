import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/aws_emulator.dart';

/// Adds the `WaitTimeSeconds` of the body of the [request] to [waits], and then answers with an empty JSON object.
Future<void> _answerEmpty(HttpRequest request, List<Object?> waits) async {
  final body = jsonDecode(await utf8.decodeStream(request)) as Map<String, Object?>;
  waits.add(body['WaitTimeSeconds']);
  request.response
    ..headers.contentType = ContentType('application', 'x-amz-json-1.0')
    ..write('{}');
  await request.response.close();
}

void main() {
  test('fromEnvironment reads the endpoint of SQS, then AWS_ENDPOINT_URL, then the endpoint of AWS', () {
    const keys = {'AWS_ACCESS_KEY_ID': 'a', 'AWS_SECRET_ACCESS_KEY': 'b', 'AWS_REGION': 'eu-west-1'};
    expect(
      SqsClient.fromEnvironment(environment: keys).valueOrNull?.endpoint,
      Uri.parse('https://sqs.eu-west-1.amazonaws.com/'),
    );
    expect(
      SqsClient.fromEnvironment(
        environment: {...keys, 'AWS_ENDPOINT_URL': 'https://127.0.0.1:9297'},
      ).valueOrNull?.endpoint,
      Uri.parse('https://127.0.0.1:9297'),
    );
    expect(
      SqsClient.fromEnvironment(
        environment: {...keys, 'AWS_ENDPOINT_URL_SQS': 'http://localhost:4566/'},
      ).valueOrNull?.endpoint,
      Uri.parse('http://localhost:4566/'),
    );
    expect(SqsClient.fromEnvironment(environment: const {}), isFail(hasIssue(code: 'cadence.required')));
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

  group('receive', () {
    late HttpServer server;
    late List<Object?> waits;
    late SqsClient client;
    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      waits = [];
      // The test server answers each request on its own. The stream does not wait for the answer.
      // ignore: avoid-passing-async-when-sync-expected
      server.listen((request) => _answerEmpty(request, waits));
      client = SqsClient(
        signer: const SigV4(
          AwsCredentials(accessKeyId: 'a', secretAccessKey: 'b'),
          region: 'us-east-1',
          service: 'sqs',
        ),
        endpoint: Uri.parse('http://127.0.0.1:${server.port}/'),
      );
    });
    tearDown(() async {
      client.close();
      await server.close();
    });

    for (final (wait, seconds) in [
      (Duration.zero, 0),
      (const Duration(seconds: 1), 1),
      (const Duration(minutes: 1), 20),
    ]) {
      test('sends the wait of $wait as $seconds seconds', () async {
        expect(await client.receive('http://queue', wait: wait), isPass(isEmpty));
        expect(waits, [seconds]);
      });
    }
  });

  group('on the AWS Emulator', skip: noEmulator, () {
    useEmulator();
    late SqsClient client;
    late String url;

    setUp(() async {
      client = emulatorSqs();
      final name = 'cadence-${Random().nextInt(1 << 30)}';
      expect(await client('CreateQueue', {'QueueName': name}), isPass());
      url = (await client.queueUrl(name)).valueOrNull!;
    });
    tearDown(() async {
      await client('DeleteQueue', {'QueueUrl': url});
      client.close();
    });

    test('a message goes in, comes out with its receive count, and a delete removes it', () async {
      expect(await client.send(url, '{"jobId":"job_1"}'), isPass());
      final first = (await client.receive(url, visibility: const Duration(seconds: 30))).valueOrNull!;
      expect(first.map((message) => (message.body, message.receiveCount)), [('{"jobId":"job_1"}', 1)]);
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
