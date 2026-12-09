import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/aws_emulator.dart';

final start = DateTime.utc(2026, 12, 8, 9);
const lease = Duration(minutes: 2);
const grace = Duration(seconds: 30);

EffectEnvelope envelope(String id) => EffectEnvelope(
  effectId: EffectId(id),
  type: 'ProductCreated',
  data: {'id': 'prd_$id'},
  eager: false,
  requestId: RequestId('req_$id'),
  endpoint: 'CreateProduct',
  recordedAt: start,
);

/// A store on a new table in the AWS Emulator. The relay has no work. An append of a request runs in a work.
final class DynamoOutboxStoreUnderTest implements OutboxStoreUnderTest {
  DynamoOutboxStoreUnderTest._(this.client, this.table);

  static Future<DynamoOutboxStoreUnderTest> create() async {
    final client = emulatorDynamo();
    final table = 'cadence_outbox_${Random().nextInt(1 << 30)}';
    expect(await createTable(client, DynamoOutboxStore.tableDefinition(table)), isPass());
    return DynamoOutboxStoreUnderTest._(client, table);
  }

  final DynamoDbClient client;
  final String table;
  final clock = MkClock(start);
  late final work = BatchedUnitOfWork<DynamoDbClient, DynamoOutboxStore>(
    client: (root) => root,
    bind: (root, batch, work) => DynamoOutboxStore(client: root, table: table, batch: batch, clock: clock),
  );

  Future<Work<DynamoOutboxStore>> begin() async => (await work.begin(client, requestId: 'req')).valueOrNull!;

  @override
  late final DynamoOutboxStore store = DynamoOutboxStore(client: client, table: table, clock: clock);

  @override
  DateTime get now => clock.now();

  @override
  void advance(Duration duration) => clock.advance(duration);

  @override
  Future<Checked<void>> appendInWork(List<EffectEnvelope> envelopes, {required bool commit}) async {
    final begun = await begin();
    final result = await begun.deps.append(envelopes);
    if (commit && result is Pass<void>) {
      if (await begun.commit() case Fail(:final issues)) return Fail(issues);
    } else {
      await begun.rollback();
    }
    return result;
  }

  @override
  Future<OutboxStore> relay() async => DynamoOutboxStore(client: client, table: table, clock: clock);

  @override
  Future<void> close() async {
    await client('DeleteTable', {'TableName': table});
    client.close();
  }
}

void main() {
  group('DynamoOutboxStore', skip: noEmulator, () {
    useEmulator();
    runOutboxStoreConformance('DynamoOutboxStore', DynamoOutboxStoreUnderTest.create);

    group('store', () {
      late DynamoOutboxStoreUnderTest underTest;

      setUp(() async => underTest = await DynamoOutboxStoreUnderTest.create());
      tearDown(() => underTest.close());

      group('inspect of three entries, one of them dead', () {
        setUp(() async {
          expect(await underTest.appendInWork([envelope('a'), envelope('b'), envelope('c')], commit: true), isPass());
          await underTest.store.claim(limit: 1, lease: lease, eagerGrace: grace);
          final issues = Issues.single(Unexpected(StateError('no route')));
          expect(await underTest.store.dead(const EffectId('a'), issues: issues), isPass());
        });

        test('gives the open entries', () async {
          final open = (await underTest.store.inspect()).valueOrNull!;
          expect(open.map((record) => record.effectId), unorderedEquals(['b', 'c']));
          expect(open.first.toData(), containsPair('endpoint', 'CreateProduct'));
        });

        test('gives at most the limit', () async {
          expect((await underTest.store.inspect(limit: 1)).valueOrNull, hasLength(1));
        });

        test('with failed, gives the dead entries with their issue codes', () async {
          final dead = (await underTest.store.inspect(failed: true)).valueOrNull!.single;
          expect((dead.effectId, dead.status, dead.attempts), ('a', 'dead', 1));
          expect(dead.issues, ['cadence.unexpected']);
        });
      });

      test('data that is not Data gives a Fail, and the store writes no entry of the batch', () async {
        final bad = EffectEnvelope(
          effectId: const EffectId('x'),
          type: 'ProductCreated',
          data: {'at': Object()},
          eager: false,
          requestId: const RequestId('req_x'),
          endpoint: 'CreateProduct',
          recordedAt: start,
        );
        expect(await underTest.store.append([envelope('a'), bad]), isFail());
        expect(await underTest.appendInWork([bad], commit: true), isFail());
        expect((await underTest.store.inspect()).valueOrNull, isEmpty);
      });

      test('a dead entry keeps its issues, and leaves the index of the open entries', () async {
        expect(await underTest.appendInWork([envelope('b')], commit: true), isPass());
        await underTest.store.claim(limit: 10, lease: lease, eagerGrace: grace);
        expect(
          await underTest.store.dead(const EffectId('b'), issues: Issues.single(Unexpected(StateError('no route')))),
          isPass(),
        );
        final read = await underTest.client('GetItem', {
          'TableName': underTest.table,
          'Key': {
            'pk': {'S': 'b'},
          },
        });
        final item = read.valueOrNull!['Item']! as Map<String, Object?>;
        expect(item['status'], {'S': 'dead'});
        expect((item['issues']! as Map)['S'], contains('"internal":true'));
        expect(item, isNot(contains('open')), reason: 'the index holds only the open entries');
      });

      test('reads the issues of an item in the stored form of an earlier version', () async {
        expect(await underTest.appendInWork([envelope('a')], commit: true), isPass());
        await underTest.store.claim(limit: 10, lease: lease, eagerGrace: grace);
        final issues = Issues.single(const NotFound('note', id: 'nte_1'));
        expect(await underTest.store.retryLater(const EffectId('a'), at: start, issues: issues), isPass());
        final updated = await underTest.client('UpdateItem', {
          'TableName': underTest.table,
          'Key': {
            'pk': {'S': 'a'},
          },
          'UpdateExpression': 'SET issues = :issues',
          'ExpressionAttributeValues': {
            ':issues': {'S': storedForm},
          },
        });
        expect(updated, isPass());
        final read = (await underTest.store.claim(limit: 10, lease: lease, eagerGrace: grace)).valueOrNull!;
        expect(
          read.single.issues!.map((issue) => [issue.code, issue.kind.status, issue.params, issue.visibility]),
          [
            [
              'cadence.not_found',
              404,
              {'resource': 'note', 'id': 'nte_1'},
              Visibility.public,
            ],
            ['cadence.unexpected', 500, <String, Object?>{}, Visibility.internal],
          ],
        );
      });

      test('a closed work refuses each call', () async {
        final begun = await underTest.begin();
        await begun.commit();
        final store = begun.deps;
        expect(await store.append([envelope('a')]), isFail(hasIssue(code: 'cadence.work_closed')));
        expect(
          await store.claim(limit: 1, lease: lease, eagerGrace: grace),
          isFail(hasIssue(code: 'cadence.work_closed')),
        );
        expect(await store.delivered(const EffectId('a')), isFail(hasIssue(code: 'cadence.work_closed')));
      });
    });
  });
}

/// The issues of a failed attempt, as a store of version 0.2.1 wrote them.
const storedForm =
    '[{"code":"cadence.not_found","status":404,"params":{"resource":"note","id":"nte_1"},"internal":false},{"code":"cadence.unexpected","status":500,"params":{},"internal":true}]';
