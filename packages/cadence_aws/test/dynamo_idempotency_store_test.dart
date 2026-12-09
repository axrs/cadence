import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/aws_emulator.dart';

/// A store on a new table in the AWS Emulator. [complete] runs in a work, and the work commits.
final class DynamoIdempotencyStoreUnderTest implements IdempotencyStoreUnderTest, IdempotencyStore {
  DynamoIdempotencyStoreUnderTest._(this.client, this.table);

  static Future<DynamoIdempotencyStoreUnderTest> create() async {
    final client = emulatorDynamo();
    final table = 'cadence_idempotency_${Random().nextInt(1 << 30)}';
    expect(await createTable(client, DynamoIdempotencyStore.tableDefinition(table)), isPass());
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
    await client('DeleteTable', {'TableName': table});
    client.close();
  }

  @override
  Future<Checked<IdempotencyClaim>> claim(
    IdempotencyScopedKey key,
    String fingerprint, {
    required Duration lease,
  }) async => (await begin()).deps.claim(key, fingerprint, lease: lease);

  @override
  Future<Checked<void>> complete(
    IdempotencyScopedKey key,
    StoredResponse response, {
    required Duration retention,
  }) async {
    final begun = await begin();
    if (await begun.deps.complete(key, response, retention: retention) case Fail(:final issues)) {
      return Fail(issues);
    }
    return begun.commit();
  }

  @override
  Future<Checked<void>> release(IdempotencyScopedKey key) async => (await begin()).deps.release(key);
}

void main() {
  final skip = noEmulator;

  group('DynamoIdempotencyStore', skip: skip, () {
    useEmulator();
    runIdempotencyStoreConformance('DynamoIdempotencyStore', DynamoIdempotencyStoreUnderTest.create);

    const key = IdempotencyScopedKey(subject: 'usr_1', endpoint: 'CreateRefund', key: 'k1');
    const response = StoredResponse(status: 201, data: {'id': 'ref_1'}, contract: 'OutgoingRefund');
    late DynamoIdempotencyStoreUnderTest underTest;

    setUp(() async => underTest = await DynamoIdempotencyStoreUnderTest.create());
    tearDown(() => underTest.close());

    test('a completion that rolls back keeps the claim in progress', () async {
      await underTest.claim(key, 'f1', lease: const Duration(minutes: 1));
      final begun = await underTest.begin();
      expect(await begun.deps.complete(key, response, retention: const Duration(hours: 1)), isPass());
      expect(await begun.rollback(), isPass());
      expect(await underTest.claim(key, 'f1', lease: const Duration(minutes: 1)), isPass(isA<InProgress>()));
    });

    test('a completion commits with the data of the request', () async {
      await underTest.claim(key, 'f1', lease: const Duration(minutes: 1));
      final begun = await underTest.begin();
      begun.deps.batch.put(underTest.table, {
        'pk': {'S': 'data'},
      });
      await begun.deps.complete(key, response, retention: const Duration(hours: 1));
      expect(await begun.commit(), isPass());
      expect(await underTest.claim(key, 'f1', lease: const Duration(minutes: 1)), isPass(isA<Replay>()));
    });

    test('a completion of a key with no claim does not commit, and the data of the request is not written', () async {
      const other = IdempotencyScopedKey(subject: 'usr_1', endpoint: 'CreateRefund', key: 'k2');
      final second = await underTest.begin();
      second.deps.batch.put(underTest.table, {
        'pk': {'S': 'lost'},
      });
      await second.deps.complete(other, response, retention: const Duration(hours: 1));
      expect(await second.commit(), isFail(hasIssue(code: 'cadence.conflict')));
      final read = await underTest.client('GetItem', {
        'TableName': underTest.table,
        'Key': {
          'pk': {'S': 'lost'},
        },
      });
      expect(read.valueOrNull, isNot(contains('Item')));
    });

    group('with a request whose lease ended, and a second request that claimed the key again', () {
      const lease = Duration(minutes: 1);
      late Work<DynamoIdempotencyStore> first;
      late Work<DynamoIdempotencyStore> second;
      setUp(() async {
        first = await underTest.begin();
        expect(await first.deps.claim(key, 'f1', lease: lease), isPass(isA<Fresh>()));
        underTest.advance(const Duration(minutes: 2));
        second = await underTest.begin();
        expect(await second.deps.claim(key, 'f1', lease: lease), isPass(isA<Fresh>()));
      });

      test('the first request does not commit, and does not release the new claim', () async {
        await first.deps.complete(key, response, retention: const Duration(hours: 1));
        expect(await first.commit(), isFail(hasIssue(code: 'cadence.conflict')));
        expect(await first.deps.release(key), isPass());
        expect(await underTest.claim(key, 'f1', lease: lease), isPass(isA<InProgress>()));
      });

      test('the second request completes its own claim', () async {
        await second.deps.complete(key, response, retention: const Duration(hours: 1));
        expect(await second.commit(), isPass());
        expect(await underTest.claim(key, 'f1', lease: lease), isPass(isA<Replay>()));
      });
    });

    test('a completion after the end of the lease does not commit, and a release keeps a complete record', () async {
      await underTest.claim(key, 'f1', lease: const Duration(minutes: 1));
      underTest.advance(const Duration(minutes: 2));
      final late = await underTest.begin();
      await late.deps.complete(key, response, retention: const Duration(hours: 1));
      expect(await late.commit(), isFail(hasIssue(code: 'cadence.conflict')));

      underTest.advance(const Duration(minutes: 2));
      await underTest.claim(key, 'f1', lease: const Duration(minutes: 1));
      expect(await underTest.complete(key, response, retention: const Duration(hours: 1)), isPass());
      expect(await underTest.release(key), isPass());
      expect(await underTest.claim(key, 'f1', lease: const Duration(minutes: 1)), isPass(isA<Replay>()));
    });

    test('a closed work refuses a completion, and a release still works after the work closes', () async {
      await underTest.claim(key, 'f1', lease: const Duration(minutes: 1));
      final begun = await underTest.begin();
      await begun.rollback();
      expect(
        await begun.deps.complete(key, response, retention: const Duration(hours: 1)),
        isFail(hasIssue(code: 'cadence.work_closed')),
      );
      expect(await begun.deps.release(key), isPass());
      expect(await underTest.claim(key, 'f2', lease: const Duration(minutes: 1)), isPass(isA<Fresh>()));
    });
  });
}
