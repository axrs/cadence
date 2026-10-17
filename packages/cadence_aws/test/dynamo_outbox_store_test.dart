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
  effectId: id,
  type: 'ProductCreated',
  data: {'id': 'prd_$id'},
  eager: false,
  requestId: 'req_$id',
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
    final result = await begun.dependencies.append(envelopes);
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
    await client.call('DeleteTable', {'TableName': table});
    client.close();
  }
}

void main() {
  group('DynamoOutboxStore', skip: noEmulator, () {
    runOutboxStoreConformance('DynamoOutboxStore', DynamoOutboxStoreUnderTest.create);

    group('store', () {
      late DynamoOutboxStoreUnderTest underTest;

      setUp(() async => underTest = await DynamoOutboxStoreUnderTest.create());
      tearDown(() => underTest.close());

      test('inspect gives the open entries oldest first, or the dead entries with their issue codes', () async {
        expect(await underTest.appendInWork([envelope('a'), envelope('b'), envelope('c')], commit: true), isPass());
        await underTest.store.claim(limit: 1, lease: lease, eagerGrace: grace);
        expect(await underTest.store.dead('a', issues: Issues.single(Unexpected(StateError('no route')))), isPass());
        final open = (await underTest.store.inspect()).valueOrNull!;
        expect([for (final record in open) record.effectId], unorderedEquals(['b', 'c']));
        expect(open.first.toData(), containsPair('endpoint', 'CreateProduct'));
        expect((await underTest.store.inspect(limit: 1)).valueOrNull, hasLength(1));
        final dead = (await underTest.store.inspect(failed: true)).valueOrNull!.single;
        expect((dead.effectId, dead.status, dead.attempts), ('a', 'dead', 1));
        expect(dead.issues, ['cadence.unexpected']);
      });

      test('a dead entry keeps its issues, and leaves the index of the open entries', () async {
        expect(await underTest.appendInWork([envelope('b')], commit: true), isPass());
        await underTest.store.claim(limit: 10, lease: lease, eagerGrace: grace);
        expect(await underTest.store.dead('b', issues: Issues.single(Unexpected(StateError('no route')))), isPass());
        final read = await underTest.client.call('GetItem', {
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

      test('a closed work refuses each call', () async {
        final begun = await underTest.begin();
        await begun.commit();
        final store = begun.dependencies;
        expect(await store.append([envelope('a')]), isFail(hasIssue(code: 'cadence.work_closed')));
        expect(
          await store.claim(limit: 1, lease: lease, eagerGrace: grace),
          isFail(hasIssue(code: 'cadence.work_closed')),
        );
        expect(await store.delivered('a'), isFail(hasIssue(code: 'cadence.work_closed')));
      });
    });
  });
}
