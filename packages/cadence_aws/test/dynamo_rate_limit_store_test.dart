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
final start = DateTime.utc(2026, 12, 9, 10, 0, 7);

RateLimitCheck check(
  String policy, {
  int limit = 3,
  Duration? per = const Duration(minutes: 1),
  CalendarWindow? every,
  int cost = 1,
  RateLimitAlgorithm algorithm = RateLimitAlgorithm.slidingWindow,
  String bucket = 'per-ip|203.0.113.7',
}) => RateLimitCheck(
  policy: policy,
  bucket: '$policy|$bucket',
  limit: limit,
  per: every == null ? per : null,
  every: every,
  cost: cost,
  algorithm: algorithm,
);

/// A decision as text, so that the test can compare two stores.
String describe(Checked<RateLimitDecision> result) => switch (result) {
  Pass(value: Allowed(:final states)) => 'allowed ${[for (final s in states) '${s.remaining}/${s.resetIn}']}',
  Pass(value: Limited(:final states, :final policy, :final retryAfter)) =>
    'limited $policy $retryAfter ${[for (final s in states) s.remaining]}',
  Fail(:final issues) => 'fail $issues',
};

void main() {
  group('DynamoRateLimitStore', skip: dynamoUrl == null ? 'set CADENCE_DYNAMODB_URL to run' : null, () {
    late DynamoDbClient client;
    late String table;
    late DynamoRateLimitStore store;

    setUp(() async {
      client = DynamoDbClient(
        signer: const SigV4(keys, region: 'us-east-1', service: 'dynamodb'),
        endpoint: Uri.parse(dynamoUrl!),
      );
      table = 'cadence_rate_${Random().nextInt(1 << 30)}';
      expect(await client.call('CreateTable', DynamoRateLimitStore.tableDefinition(table)), isPass());
      store = DynamoRateLimitStore(client: client, table: table);
    });

    tearDown(() async {
      await client.call('DeleteTable', {'TableName': table});
      client.close();
    });

    /// Sends the same [checks] at each of the [times] to the store and to an `InMemoryRateLimitStore`.
    Future<void> sameAsMemory(List<RateLimitCheck> checks, List<Duration> times) async {
      final memory = InMemoryRateLimitStore();
      for (final at in times) {
        final now = start.add(at);
        final expected = describe(await memory.consume(checks, now: now));
        expect(describe(await store.consume(checks, now: now)), expected, reason: 'at $at');
      }
    }

    final burst = [
      for (var i = 0; i < 5; i++) Duration(seconds: i),
      const Duration(seconds: 40),
      const Duration(seconds: 70),
      const Duration(seconds: 75),
      const Duration(minutes: 3),
    ];

    for (final algorithm in [
      RateLimitAlgorithm.slidingWindow,
      RateLimitAlgorithm.fixedWindow,
      RateLimitAlgorithm.tokenBucket,
    ]) {
      test('${algorithm.name} decides the same as the memory store', () async {
        await sameAsMemory([check('a', algorithm: algorithm)], burst);
      });
    }

    test('a calendar window and a cost decide the same as the memory store', () async {
      await sameAsMemory(
        [check('day', limit: 5, cost: 2, every: CalendarWindow.day)],
        [
          Duration.zero,
          const Duration(hours: 1),
          const Duration(hours: 2),
          const Duration(hours: 14),
        ],
      );
    });

    test('a limited policy counts in no policy', () async {
      final checks = [check('wide', limit: 10), check('narrow', limit: 1)];
      await sameAsMemory(checks, [Duration.zero, const Duration(seconds: 1), const Duration(seconds: 2)]);
      final read = await client.call('Scan', {'TableName': table});
      final counts = {
        for (final item in (read.valueOrNull!['Items']! as List).cast<Map<String, Object?>>())
          (item['pk']! as Map)['S']: (item['current']! as Map)['N'],
      };
      expect(counts.values, ['1', '1'], reason: 'only the first request counted: $counts');
    });

    test('requests at the same time never pass more than the limit', () async {
      final busy = DynamoRateLimitStore(client: client, table: table, attempts: 100);
      final checks = [check('a', limit: 5, algorithm: RateLimitAlgorithm.fixedWindow)];
      final results = await Future.wait([for (var i = 0; i < 20; i++) busy.consume(checks, now: start)]);
      expect(results.whereType<Fail<RateLimitDecision>>(), isEmpty);
      expect(results.where((result) => result.valueOrNull is Allowed), hasLength(5));
    });

    test('no checks are allowed with no call', () async {
      final offline = DynamoRateLimitStore(
        client: DynamoDbClient(
          signer: const SigV4(keys, region: 'us-east-1', service: 'dynamodb'),
          endpoint: Uri.parse('http://127.0.0.1:9/'),
        ),
        table: table,
      );
      expect(await offline.consume(const [], now: start), isPass(isA<Allowed>()));
      expect(await offline.consume([check('a')], now: start), isFail(hasIssue(code: 'cadence.upstream_failed')));
    });
  });
}
