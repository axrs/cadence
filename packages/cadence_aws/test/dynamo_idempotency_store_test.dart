import 'dart:io';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// The address of DynamoDB Local. If it is not set, the tests are skipped.
final dynamoUrl = Platform.environment['CADENCE_DYNAMODB_URL'];

const keys = AwsCredentials(accessKeyId: 'AKIDLOCAL', secretAccessKey: 'local');

/// A store on a new table of DynamoDB Local. [complete] runs in a work, and the work commits.
final class DynamoIdempotencyStoreUnderTest implements IdempotencyStoreUnderTest, IdempotencyStore {
  DynamoIdempotencyStoreUnderTest._(this.client, this.table);

  static Future<DynamoIdempotencyStoreUnderTest> create() async {
    final client = DynamoDbClient(
      signer: const SigV4(keys, region: 'us-east-1', service: 'dynamodb'),
      endpoint: Uri.parse(dynamoUrl!),
    );
    final table = 'cadence_idempotency_${Random().nextInt(1 << 30)}';
    expect(await client.call('CreateTable', DynamoIdempotencyStore.tableDefinition(table)), isPass());
    return DynamoIdempotencyStoreUnderTest._(client, table);
  }

  final DynamoDbClient client;
  final String table;
  final clock = MkClock(DateTime.utc(2026, 12, 6));
  late final work = BatchedUnitOfWork<DynamoDbClient, DynamoIdempotencyStore>(
    client: (root) => root,
    bind: (root, batch, work) => DynamoIdempotencyStore(client: root, batch: batch, table: table, clock: clock),
  );

  Future<Work<DynamoIdempotencyStore>> begin() async => (await work.begin(client, requestId: 'req')).valueOrNull!;

  @override
  IdempotencyStore get store => this;

  @override
  void advance(Duration duration) => clock.advance(duration);

  @override
  Future<void> close() async {
    await client.call('DeleteTable', {'TableName': table});
    client.close();
  }

  @override
  Future<Checked<IdempotencyClaim>> claim(
    IdempotencyScopedKey key,
    String fingerprint, {
    required Duration lease,
  }) async => (await begin()).dependencies.claim(key, fingerprint, lease: lease);

  @override
  Future<Checked<void>> complete(
    IdempotencyScopedKey key,
    StoredResponse response, {
    required Duration retention,
  }) async {
    final begun = await begin();
    if (await begun.dependencies.complete(key, response, retention: retention) case Fail(:final issues)) {
      return Fail(issues);
    }
    return begun.commit();
  }

  @override
  Future<Checked<void>> release(IdempotencyScopedKey key) async => (await begin()).dependencies.release(key);
}

void main() {
  final skip = dynamoUrl == null ? 'set CADENCE_DYNAMODB_URL to run' : null;

  group('DynamoIdempotencyStore', skip: skip, () {
    runIdempotencyStoreConformance('DynamoIdempotencyStore', DynamoIdempotencyStoreUnderTest.create);

    const key = IdempotencyScopedKey(subject: 'usr_1', endpoint: 'CreateRefund', key: 'k1');
    const response = StoredResponse(status: 201, data: {'id': 'ref_1'}, contract: 'OutgoingRefund');
    late DynamoIdempotencyStoreUnderTest underTest;

    setUp(() async => underTest = await DynamoIdempotencyStoreUnderTest.create());
    tearDown(() => underTest.close());

    test('a completion that rolls back keeps the claim in progress', () async {
      await underTest.claim(key, 'f1', lease: const Duration(minutes: 1));
      final begun = await underTest.begin();
      expect(await begun.dependencies.complete(key, response, retention: const Duration(hours: 1)), isPass());
      expect(await begun.rollback(), isPass());
      expect(await underTest.claim(key, 'f1', lease: const Duration(minutes: 1)), isPass(isA<InProgress>()));
    });

    test('a completion commits with the data of the request, or neither commits', () async {
      await underTest.claim(key, 'f1', lease: const Duration(minutes: 1));
      final begun = await underTest.begin();
      final batch = begun.dependencies.batch;
      batch.put(underTest.table, {
        'pk': {'S': 'data'},
      });
      await begun.dependencies.complete(key, response, retention: const Duration(hours: 1));
      expect(await begun.commit(), isPass());
      expect(await underTest.claim(key, 'f1', lease: const Duration(minutes: 1)), isPass(isA<Replay>()));

      // The claim of an other key is not there. The commit fails, and the data of the batch is not written.
      const other = IdempotencyScopedKey(subject: 'usr_1', endpoint: 'CreateRefund', key: 'k2');
      final second = await underTest.begin();
      second.dependencies.batch.put(underTest.table, {
        'pk': {'S': 'lost'},
      });
      await second.dependencies.complete(other, response, retention: const Duration(hours: 1));
      expect(await second.commit(), isFail(hasIssue(code: 'cadence.conflict')));
      final read = await underTest.client.call('GetItem', {
        'TableName': underTest.table,
        'Key': {
          'pk': {'S': 'lost'},
        },
      });
      expect(read.valueOrNull, isNot(contains('Item')));
    });

    test('a closed work refuses a completion, and a release still works after the work closes', () async {
      await underTest.claim(key, 'f1', lease: const Duration(minutes: 1));
      final begun = await underTest.begin();
      await begun.rollback();
      expect(
        await begun.dependencies.complete(key, response, retention: const Duration(hours: 1)),
        isFail(hasIssue(code: 'cadence.work_closed')),
      );
      expect(await begun.dependencies.release(key), isPass());
      expect(await underTest.claim(key, 'f2', lease: const Duration(minutes: 1)), isPass(isA<Fresh>()));
    });
  });
}
