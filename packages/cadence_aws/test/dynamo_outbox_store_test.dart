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
final start = DateTime.utc(2026, 12, 8, 9);
const lease = Duration(minutes: 2);
const grace = Duration(seconds: 30);

EffectEnvelope envelope(String id, {Duration after = Duration.zero, bool eager = false, String? orderingKey}) =>
    EffectEnvelope(
      effectId: id,
      type: 'ProductCreated',
      data: {'id': 'prd_$id', 'at': DataTimestamp(start), 'price': DataDecimal.parse('19.90').valueOrNull},
      eager: eager,
      requestId: 'req_$id',
      endpoint: 'CreateProduct',
      recordedAt: start.add(after),
      orderingKey: orderingKey,
      traceId: 'trace_$id',
      traceparent: '00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01',
      subject: 'usr_1',
      version: '1',
    );

void main() {
  group('DynamoOutboxStore', skip: dynamoUrl == null ? 'set CADENCE_DYNAMODB_URL to run' : null, () {
    late DynamoDbClient client;
    late String table;
    late MkClock clock;
    late DynamoOutboxStore relay;
    late BatchedUnitOfWork<DynamoDbClient, DynamoOutboxStore> work;

    setUp(() async {
      client = DynamoDbClient(
        signer: const SigV4(keys, region: 'us-east-1', service: 'dynamodb'),
        endpoint: Uri.parse(dynamoUrl!),
      );
      table = 'cadence_outbox_${Random().nextInt(1 << 30)}';
      expect(await client.call('CreateTable', DynamoOutboxStore.tableDefinition(table)), isPass());
      clock = MkClock(start);
      relay = DynamoOutboxStore(client: client, table: table, clock: clock);
      work = BatchedUnitOfWork(
        client: (root) => root,
        bind: (root, batch, work) => DynamoOutboxStore(client: root, table: table, batch: batch, clock: clock),
      );
    });

    tearDown(() async {
      await client.call('DeleteTable', {'TableName': table});
      client.close();
    });

    Future<Work<DynamoOutboxStore>> begin() async => (await work.begin(client, requestId: 'req')).valueOrNull!;

    /// Appends the [envelopes] in a work, and commits it.
    Future<void> append(List<EffectEnvelope> envelopes) async {
      final begun = await begin();
      expect(await begun.dependencies.append(envelopes), isPass());
      expect(await begun.commit(), isPass());
    }

    Future<List<OutboxEntry>> claim({int limit = 10}) async =>
        (await relay.claim(limit: limit, lease: lease, eagerGrace: grace)).valueOrNull!;

    Future<List<String>> claimIds({int limit = 10}) async => [
      for (final entry in await claim(limit: limit)) '${entry.envelope.effectId}#${entry.attempt}',
    ];

    test('a claim gives the entries in the sequence of their record time, with their envelope', () async {
      await append([
        envelope('b', after: const Duration(seconds: 2)),
        envelope('a', after: const Duration(seconds: 1)),
      ]);
      clock.advance(const Duration(seconds: 5));
      final entries = await claim();
      expect([for (final entry in entries) entry.envelope.effectId], ['a', 'b']);
      final first = entries.first;
      expect([first.attempt, first.issues], [1, null]);
      expect(first.envelope.recordedAt, start.add(const Duration(seconds: 1)));
      expect(
        [first.envelope.subject, first.envelope.version, first.envelope.endpoint, first.envelope.traceId],
        ['usr_1', '1', 'CreateProduct', 'trace_a'],
      );
      expect(first.envelope.traceparent, '00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01');
      // The store keeps the Data as JSON, so the timestamp and the decimal are text.
      expect(first.envelope.data, {'id': 'prd_a', 'at': '2026-12-08T09:00:00.000Z', 'price': '19.90'});
    });

    test('a claimed entry waits for the end of its lease, and the next claim adds an attempt', () async {
      await append([envelope('a')]);
      expect(await claimIds(), ['a#1']);
      expect(await claimIds(), isEmpty);
      clock.advance(lease);
      expect(await claimIds(), ['a#2']);
    });

    test('the limit and the time of a due entry hold', () async {
      clock.advance(const Duration(seconds: 5));
      await append([envelope('a'), envelope('b', after: const Duration(seconds: 1)), envelope('c', after: lease)]);
      expect(await claimIds(limit: 1), ['a#1']);
      expect(await claimIds(), ['b#1']);
      clock.advance(lease);
      expect(await claimIds(), ['a#2', 'b#2', 'c#1']);
    });

    test('an eager entry waits for its grace before the first claim', () async {
      await append([envelope('a', eager: true)]);
      clock.advance(grace - const Duration(seconds: 1));
      expect(await claimIds(), isEmpty);
      clock.advance(const Duration(seconds: 1));
      expect(await claimIds(), ['a#1']);
    });

    test('an ordering key keeps its sequence until the earlier entry is delivered or dead', () async {
      await append([
        envelope('a1', orderingKey: 'prd_1'),
        envelope('a2', after: const Duration(seconds: 1), orderingKey: 'prd_1'),
        envelope('a3', after: const Duration(seconds: 2), orderingKey: 'prd_1'),
        envelope('b1', after: const Duration(seconds: 3), orderingKey: 'prd_2'),
      ]);
      clock.advance(const Duration(seconds: 5));
      expect(await claimIds(), ['a1#1', 'b1#1']);
      expect(await relay.delivered('a1'), isPass());
      expect(await claimIds(), ['a2#1']);
      expect(await relay.dead('a2', issues: Issues.single(const UpstreamFailed('payments'))), isPass());
      expect(await claimIds(), ['a3#1']);
    });

    test('retryLater makes the entry due later, with the issues of the attempt', () async {
      await append([envelope('a')]);
      await claimIds();
      final issues = Issues.single(const NotFound('product', 'prd_a'));
      expect(await relay.retryLater('a', at: start.add(const Duration(minutes: 5)), issues: issues), isPass());
      clock.advance(const Duration(minutes: 4));
      expect(await claimIds(), isEmpty);
      clock.advance(const Duration(minutes: 1));
      final entry = (await claim()).single;
      expect(entry.attempt, 2);
      final stored = entry.issues!.single;
      expect([stored.code, stored.kind.status], ['cadence.not_found', 404]);
      expect(stored.params, issues.single.params);
    });

    test('a delivered entry and a dead entry are not claimed again, and the dead entry keeps its issues', () async {
      await append([envelope('a'), envelope('b')]);
      await claimIds();
      expect(await relay.delivered('a'), isPass());
      expect(await relay.dead('b', issues: Issues.single(Unexpected(StateError('no route')))), isPass());
      clock.advance(lease);
      expect(await claimIds(), isEmpty);
      final read = await client.call('GetItem', {
        'TableName': table,
        'Key': {
          'pk': {'S': 'b'},
        },
      });
      final item = read.valueOrNull!['Item']! as Map<String, Object?>;
      expect(item['status'], {'S': 'dead'});
      expect((item['issues']! as Map)['S'], contains('"internal":true'));
      expect(item, isNot(contains('open')), reason: 'the index holds only the open entries');
    });

    test('an unknown entry is NotFound', () async {
      final issues = Issues.single(const UpstreamFailed('payments'));
      expect(await relay.delivered('none'), isFail(hasIssue(code: 'cadence.not_found')));
      expect(await relay.retryLater('none', at: start, issues: issues), isFail(hasIssue(code: 'cadence.not_found')));
      expect(await relay.dead('none', issues: issues), isFail(hasIssue(code: 'cadence.not_found')));
    });

    test('a second entry with the same effect id is a Conflict', () async {
      await append([envelope('a')]);
      final duplicate = isFail(hasIssue(code: 'cadence.conflict', params: containsPair('reason', 'duplicate_effect')));
      expect(await (await begin()).dependencies.append([envelope('a')]), duplicate);
      expect(await (await begin()).dependencies.append([envelope('b'), envelope('b')]), duplicate);
      expect(await relay.append([envelope('a')]), duplicate);
    });

    test('a rollback of the request removes its entries, and a relay can append with no work', () async {
      final begun = await begin();
      await begun.dependencies.append([envelope('a')]);
      await begun.rollback();
      expect(await claimIds(), isEmpty);
      expect(await relay.append([envelope('b')]), isPass());
      expect(await claimIds(), ['b#1']);
    });

    test('two relays at the same time claim different entries', () async {
      await append([
        for (final id in ['a', 'b', 'c', 'd']) envelope(id),
      ]);
      final other = DynamoOutboxStore(client: client, table: table, clock: clock);
      final both = await Future.wait([
        relay.claim(limit: 10, lease: lease, eagerGrace: grace),
        other.claim(limit: 10, lease: lease, eagerGrace: grace),
      ]);
      final ids = [
        for (final result in both)
          for (final entry in result.valueOrNull!) entry.envelope.effectId,
      ];
      expect(ids..sort(), ['a', 'b', 'c', 'd'], reason: 'each entry is claimed one time');
    });

    test('a closed work refuses each call', () async {
      final begun = await begin();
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
}
