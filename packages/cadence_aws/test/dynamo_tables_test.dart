import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_aws/src/dynamo_tables.dart';
import 'package:test/test.dart';

void main() {
  test('a pk table has the string key pk and payment for each request', () {
    expect(pkTableDefinition('notes'), {
      'TableName': 'notes',
      'AttributeDefinitions': [
        {'AttributeName': 'pk', 'AttributeType': 'S'},
      ],
      'KeySchema': [
        {'AttributeName': 'pk', 'KeyType': 'HASH'},
      ],
      'BillingMode': 'PAY_PER_REQUEST',
    });
  });

  test('the stores with one key share the pk table', () {
    final tables = [
      DynamoIdempotencyStore.tableDefinition('t'),
      DynamoRateLimitStore.tableDefinition('t'),
      DynamoSessionStore.tableDefinition('t'),
      DynamoWebhookStore.subscriptionsDefinition('t'),
    ];

    expect(tables, everyElement(pkTableDefinition('t')));
  });
}
