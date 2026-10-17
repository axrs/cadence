import 'dart:io';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// The address of DynamoDB Local, for example `http://localhost:8000/`. If it is not set, the tests that need
/// DynamoDB are skipped. Start it with `docker run -p 8000:8000 amazon/dynamodb-local -jar DynamoDBLocal.jar -inMemory`.
final dynamoUrl = Platform.environment['CADENCE_DYNAMODB_URL'];

/// The request dependencies of the tests: the batch of the work only.
typedef Deps = TransactWrite;

/// The root of the tests: the client only.
typedef Root = DynamoDbClient;

const keys = AwsCredentials(accessKeyId: 'AKIDLOCAL', secretAccessKey: 'local');

DynamoDbClient clientFor(String url) => DynamoDbClient(
  signer: const SigV4(keys, region: 'us-east-1', service: 'dynamodb'),
  endpoint: Uri.parse(url),
);

final work = BatchedUnitOfWork<Root, Deps>(client: (root) => root, bind: (root, batch, work) => batch);

Map<String, Object?> note(String id, String text) => {
  'pk': {'S': id},
  'text': {'S': text},
};

void main() {
  group('without DynamoDB', () {
    final client = clientFor('http://127.0.0.1:9/');

    test('an empty work commits with no call, and a closed work refuses each write', () async {
      final begun = (await work.begin(client, requestId: 'req_1')).valueOrNull!;
      expect(await begun.commit(), isPass());
      expect(begun.state, WorkState.closed);
      expect(begun.dependencies.put('notes', note('a', 'x')), isFail(hasIssue(code: 'cadence.work_closed')));
      expect(await begun.rollback(), isFail(hasIssue(code: 'cadence.work_closed')));
    });

    test('a batch takes 100 items at most', () async {
      final batch = (await work.begin(client, requestId: 'req_2')).valueOrNull!.dependencies;
      for (var i = 0; i < TransactWrite.maxItems; i++) {
        expect(
          batch.delete('notes', {
            'pk': {'S': '$i'},
          }),
          isPass(),
        );
      }
      expect(
        batch.delete('notes', {
          'pk': {'S': 'x'},
        }),
        isFail(hasIssue(code: 'cadence.too_large')),
      );
      expect(batch.items, hasLength(100));
    });

    test('a write from the zone of a different work is refused', () async {
      final first = (await work.begin(client, requestId: 'req_3')).valueOrNull!;
      final second = (await work.begin(client, requestId: 'req_4')).valueOrNull!;
      final result = Work.runIn(second, () => first.dependencies.put('notes', note('a', 'x')));
      expect(result, isFail(hasIssue(code: 'cadence.work_mismatch')));
    });

    test('a failed connection gives UpstreamFailed', () async {
      final begun = (await work.begin(client, requestId: 'req_5')).valueOrNull!;
      begun.dependencies.put('notes', note('a', 'x'));
      expect(await begun.commit(), isFail(hasIssue(code: 'cadence.upstream_failed')));
    });

    test('the errors of DynamoDB become issue kinds', () {
      IssueKind of(String type, [List<String> reasons = const []]) => DynamoDbClient.errorOf({
        '__type': 'com.amazonaws.dynamodb.v20120810#$type',
        'message': 'm',
        'CancellationReasons': [
          for (final code in reasons) {'Code': code},
        ],
      }, 400);
      expect(
        of('TransactionConflictException'),
        isA<Conflict>().having((k) => k.reason, 'reason', 'concurrent_update'),
      );
      expect(
        of('TransactionCanceledException', ['None', 'TransactionConflict']),
        isA<Conflict>().having((k) => k.reason, 'reason', 'concurrent_update'),
      );
      expect(
        of('TransactionCanceledException', ['ConditionalCheckFailed', 'None']),
        isA<Conflict>().having((k) => k.reason, 'reason', 'condition_failed'),
      );
      expect(of('ThrottlingException'), isA<UpstreamFailed>().having((k) => k.upstreamStatus, 'upstreamStatus', 400));
    });

    test('fromEnvironment reads the endpoint for DynamoDB Local', () {
      final client = DynamoDbClient.fromEnvironment(const {
        'AWS_ACCESS_KEY_ID': 'a',
        'AWS_SECRET_ACCESS_KEY': 'b',
        'AWS_REGION': 'eu-west-1',
        'AWS_ENDPOINT_URL_DYNAMODB': 'http://localhost:8000/',
      });
      expect(client.valueOrNull?.endpoint, Uri.parse('http://localhost:8000/'));
      final aws = DynamoDbClient.fromEnvironment(const {
        'AWS_ACCESS_KEY_ID': 'a',
        'AWS_SECRET_ACCESS_KEY': 'b',
        'AWS_REGION': 'eu-west-1',
      });
      expect(aws.valueOrNull?.endpoint, Uri.parse('https://dynamodb.eu-west-1.amazonaws.com/'));
      expect(DynamoDbClient.fromEnvironment(const {}), isFail(hasIssue(code: 'cadence.required')));
    });
  });

  group('on DynamoDB Local', skip: dynamoUrl == null ? 'set CADENCE_DYNAMODB_URL to run' : null, () {
    late DynamoDbClient client;
    late String table;

    setUp(() async {
      client = clientFor(dynamoUrl!);
      table = 'cadence_${Random().nextInt(1 << 30)}';
      final created = await client.call('CreateTable', {
        'TableName': table,
        'AttributeDefinitions': [
          {'AttributeName': 'pk', 'AttributeType': 'S'},
        ],
        'KeySchema': [
          {'AttributeName': 'pk', 'KeyType': 'HASH'},
        ],
        'BillingMode': 'PAY_PER_REQUEST',
      });
      expect(created, isPass());
    });

    tearDown(() async {
      await client.call('DeleteTable', {'TableName': table});
      client.close();
    });

    Future<Object?> textOf(String id) async {
      final read = (await client.call('GetItem', {
        'TableName': table,
        'Key': {
          'pk': {'S': id},
        },
        'ConsistentRead': true,
      })).valueOrNull!;
      return ((read['Item'] as Map<String, Object?>?)?['text'] as Map<String, Object?>?)?['S'];
    }

    test('a commit writes every item of the batch', () async {
      final begun = (await work.begin(client, requestId: 'req_1')).valueOrNull!;
      expect(begun.dependencies.put(table, note('a', 'first')), isPass());
      expect(begun.dependencies.put(table, note('b', 'second')), isPass());
      expect(await textOf('a'), isNull, reason: 'nothing is written before the commit');
      expect(await begun.commit(), isPass());
      expect([await textOf('a'), await textOf('b')], ['first', 'second']);
    });

    test('a rollback writes nothing', () async {
      final begun = (await work.begin(client, requestId: 'req_2')).valueOrNull!;
      begun.dependencies.put(table, note('a', 'first'));
      expect(await begun.rollback(), isPass());
      expect(await textOf('a'), isNull);
    });

    test('a failed condition gives a Conflict, and no item of the batch is written', () async {
      final first = (await work.begin(client, requestId: 'req_3')).valueOrNull!;
      first.dependencies.put(table, note('a', 'first'));
      await first.commit();

      final second = (await work.begin(client, requestId: 'req_4')).valueOrNull!;
      second.dependencies
        ..put(table, note('b', 'second'))
        ..put(table, note('a', 'again'), condition: 'attribute_not_exists(pk)');
      final committed = await second.commit();
      expect(committed, isFail(hasIssue(code: 'cadence.conflict', params: containsPair('reason', 'condition_failed'))));
      expect([await textOf('a'), await textOf('b')], ['first', null]);
    });
  });
}
