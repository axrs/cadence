import 'dart:io';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// The address of DynamoDB Local. If it is not set, the tests are skipped.
final dynamoUrl = Platform.environment['CADENCE_DYNAMODB_URL'];

const keys = AwsCredentials(accessKeyId: 'AKIDLOCAL', secretAccessKey: 'local');

DynamoDbClient clientAt(String url) => DynamoDbClient(
  signer: const SigV4(keys, region: 'us-east-1', service: 'dynamodb'),
  endpoint: Uri.parse(url),
);

/// A store on a new table of DynamoDB Local. The store tries 100 times, so that a burst at the same time gets
/// decisions.
final class DynamoRateLimitStoreUnderTest implements RateLimitStoreUnderTest {
  DynamoRateLimitStoreUnderTest._(this.client, this.table)
    : store = DynamoRateLimitStore(client: client, table: table, attempts: 100);

  static Future<DynamoRateLimitStoreUnderTest> create() async {
    final client = clientAt(dynamoUrl!);
    final table = 'cadence_rate_${Random().nextInt(1 << 30)}';
    expect(await client.call('CreateTable', DynamoRateLimitStore.tableDefinition(table)), isPass());
    return DynamoRateLimitStoreUnderTest._(client, table);
  }

  final DynamoDbClient client;
  final String table;

  @override
  final DynamoRateLimitStore store;

  @override
  Future<void> close() async {
    await client.call('DeleteTable', {'TableName': table});
    client.close();
  }
}

void main() {
  group('DynamoRateLimitStore', skip: dynamoUrl == null ? 'set CADENCE_DYNAMODB_URL to run' : null, () {
    runRateLimitStoreConformance('DynamoRateLimitStore', DynamoRateLimitStoreUnderTest.create);

    test('no checks are allowed with no call', () async {
      final offline = DynamoRateLimitStore(client: clientAt('http://127.0.0.1:9/'), table: 'cadence_rate');
      final start = DateTime.utc(2026, 12, 9, 10, 0, 7);
      const check = RateLimitCheck(
        policy: 'a',
        bucket: 'a|per-ip|203.0.113.7',
        limit: 3,
        per: Duration(minutes: 1),
      );
      expect(await offline.consume(const [], now: start), isPass(isA<Allowed>()));
      expect(await offline.consume([check], now: start), isFail(hasIssue(code: 'cadence.upstream_failed')));
    });
  });
}
