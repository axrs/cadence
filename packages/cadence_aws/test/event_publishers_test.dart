import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/aws_emulator.dart';

final _suffix = Random().nextInt(1 << 30);

CloudEvent _event(String topic, {String id = 'eff_1', String? key}) => CloudEvent(
  id: id,
  type: 'ProductCreated',
  source: '/shop_service',
  time: DateTime.utc(2026, 12, 13, 10),
  topic: topic,
  data: const {'productId': 'prd_1'},
  traceparent: '00-0af7651916cd43dd8448eb211c80319c-b7ad6b7169203331-01',
  orderingKey: key,
);

void main() {
  group('on the AWS Emulator', skip: noEmulator, () {
    useEmulator();
    late SqsClient sqs;

    setUp(() => sqs = emulatorSqs());
    tearDown(() => sqs.close());

    /// Makes a queue, and gives its URL and its ARN.
    Future<(String, String)> queue(String name, {bool fifo = false}) async {
      final created = await sqs('CreateQueue', {
        'QueueName': fifo ? '$name.fifo' : name,
        if (fifo) 'Attributes': {'FifoQueue': 'true'},
      });
      final url = created.valueOrNull!['QueueUrl']! as String;
      final attributes = await sqs('GetQueueAttributes', {
        'QueueUrl': url,
        'AttributeNames': ['QueueArn'],
      });
      addTearDown(() => sqs('DeleteQueue', {'QueueUrl': url}));
      return (url, (attributes.valueOrNull!['Attributes']! as Map)['QueueArn']! as String);
    }

    /// Gives the bodies of the messages of the queue at [url], after a wait for the first one.
    Future<List<Map<String, Object?>>> bodies(String url) async {
      final messages = (await sqs.receive(url, wait: const Duration(seconds: 5))).valueOrNull!;
      return [for (final message in messages) jsonDecode(message.body) as Map<String, Object?>];
    }

    // The emulator takes the calls of EventBridge and SNS, but it does not deliver to the targets of a rule or to
    // the subscriptions of a topic. The tests with a local server check the requests.
    test('EventBridgePublisher and SnsPublisher publish to the emulator', () async {
      final events = emulatorEvents();
      final sns = emulatorSns();
      addTearDown(events.close);
      addTearDown(sns.close);
      final bus = 'cadence-bus-$_suffix';
      expect(await events('CreateEventBus', {'Name': bus}), isPass());
      addTearDown(() => events('DeleteEventBus', {'Name': bus}));
      expect(await EventBridgePublisher(events).publish(_event(bus)), isPass());

      final created = await sns('CreateTopic', {'Name': 'cadence-topic-$_suffix'});
      final topic = SnsClient.xmlText('TopicArn', created.valueOrNull!)!;
      addTearDown(() => sns('DeleteTopic', {'TopicArn': topic}));
      expect(await SnsPublisher(sns).publish(_event(topic)), isPass());
      final missing = await SnsPublisher(sns).publish(_event('$topic-missing'));
      expect(missing.issuesOrNull?.first.code, 'cadence.upstream_failed');
    });

    test('SqsPublisher sends the CloudEvent; a FIFO queue drops a second attempt of one effect', () async {
      final (url, _) = await queue('cadence-publish-$_suffix');
      expect(await SqsPublisher(sqs).publish(_event(url)), isPass());
      expect(await bodies(url), [_event(url).toData()]);

      final (fifo, _) = await queue('cadence-publish-fifo-$_suffix', fifo: true);
      expect(await SqsPublisher(sqs).publish(_event(fifo, id: 'eff_9', key: 'prd_1')), isPass());
      expect(await SqsPublisher(sqs).publish(_event(fifo, id: 'eff_9', key: 'prd_1')), isPass());
      expect(await bodies(fifo), hasLength(1));
    });

    test('a FIFO queue gets the same short id for each attempt of an effect with a long id', () async {
      final (fifo, _) = await queue('cadence-publish-long-$_suffix', fifo: true);
      final long = 'eff_${'x' * 200}';
      expect(await SqsPublisher(sqs).publish(_event(fifo, id: long)), isPass());
      expect(await SqsPublisher(sqs).publish(_event(fifo, id: long)), isPass());
      expect(await bodies(fifo), hasLength(1));
    });
  });

  group('with a local server', () {
    late HttpServer server;
    late List<(Map<String, String>, String)> requests;
    late (int, String) answer;

    setUp(() async {
      requests = [];
      answer = (200, '{}');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      // The test server answers each request on its own. The stream does not wait for the answer.
      // ignore: avoid-passing-async-when-sync-expected
      server.listen((request) async {
        final headers = <String, String>{};
        request.headers.forEach((name, values) => headers[name] = values.join(','));
        requests.add((headers, await utf8.decodeStream(request)));
        request.response.statusCode = answer.$1;
        request.response.write(answer.$2);
        await request.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    Uri endpoint() => Uri.parse('http://127.0.0.1:${server.port}/');
    const keys = AwsCredentials(accessKeyId: 'AKIDEXAMPLE', secretAccessKey: 'secret');

    test('EventBridgePublisher sends one entry with the source, the type and the CloudEvent as the detail', () async {
      answer = (200, '{"FailedEntryCount":0,"Entries":[{"EventId":"e1"}]}');
      final client = EventBridgeClient(
        signer: const SigV4(keys, region: 'us-east-1', service: 'events'),
        endpoint: endpoint(),
      );
      addTearDown(client.close);
      expect(await EventBridgePublisher(client).publish(_event('shop-events')), isPass());
      final (headers, body) = requests.single;
      expect(headers['x-amz-target'], 'AWSEvents.PutEvents');
      expect(headers['authorization'], startsWith('AWS4-HMAC-SHA256 Credential=AKIDEXAMPLE/'));
      final [entry] = (jsonDecode(body) as Map<String, Object?>)['Entries']! as List<Object?>;
      expect(entry, {
        'EventBusName': 'shop-events',
        'Source': '/shop_service',
        'DetailType': 'ProductCreated',
        'Detail': jsonEncode(_event('shop-events').toData()),
        'Time': DateTime.utc(2026, 12, 13, 10).millisecondsSinceEpoch ~/ 1000,
      });
    });

    test('EventBridgePublisher gives UpstreamFailed for a failed entry', () async {
      answer = (
        200,
        '{"FailedEntryCount":1,"Entries":[{"ErrorCode":"InternalFailure","ErrorMessage":"try again"}]}',
      );
      final client = EventBridgeClient(
        signer: const SigV4(keys, region: 'us-east-1', service: 'events'),
        endpoint: endpoint(),
      );
      addTearDown(client.close);
      final result = await EventBridgePublisher(client).publish(_event('shop-events'));
      final kind = result.issuesOrNull!.first.kind as UpstreamFailed;
      expect(('${kind.cause}', kind.service), ('InternalFailure: try again', 'events'));
    });

    test('SnsPublisher sends the message, and the group and the id of a FIFO topic', () async {
      answer = (200, '<PublishResponse><PublishResult><MessageId>m1</MessageId></PublishResult></PublishResponse>');
      final client = SnsClient(
        signer: const SigV4(keys, region: 'us-east-1', service: 'sns'),
        endpoint: endpoint(),
      );
      addTearDown(client.close);
      const fifo = 'arn:aws:sns:us-east-1:111122223333:shop.fifo';
      expect(await SnsPublisher(client).publish(_event(fifo, key: 'prd_1')), isPass());
      final (headers, body) = requests.single;
      expect(headers['content-type'], startsWith('application/x-www-form-urlencoded'));
      expect(Uri.splitQueryString(body), {
        'Action': 'Publish',
        'Version': '2010-03-31',
        'TopicArn': fifo,
        'Message': jsonEncode(_event(fifo).toData()),
        'MessageGroupId': 'prd_1',
        'MessageDeduplicationId': 'eff_1',
      });
    });

    test('SnsPublisher gives the code and the message of an error', () async {
      answer = (
        404,
        '<ErrorResponse><Error><Code>NotFound</Code><Message>Topic does not exist</Message></Error></ErrorResponse>',
      );
      final client = SnsClient(
        signer: const SigV4(keys, region: 'us-east-1', service: 'sns'),
        endpoint: endpoint(),
      );
      addTearDown(client.close);
      final result = await SnsPublisher(client).publish(_event('arn:aws:sns:us-east-1:111122223333:shop'));
      final kind = result.issuesOrNull!.first.kind as UpstreamFailed;
      expect(('${kind.cause}', kind.upstreamStatus), ('NotFound: Topic does not exist', 404));
    });
  });
}
