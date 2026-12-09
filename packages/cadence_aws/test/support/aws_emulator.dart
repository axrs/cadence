import 'dart:io';

import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_aws/testing.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// The variables of the AWS SDKs for the AWS Emulator of the tests.
///
/// [useEmulator] sets them before the first test of its group.
late Map<String, String> emulator;

/// The reason to skip a test with no emulator, or `null`.
final String? noEmulator = awsEmulatorSkip;

/// Gives the AWS Emulator to the tests of the group, and sets [emulator].
///
/// Call this function in each group that is skipped with [noEmulator]. Before the first test, it starts the shared
/// container of the emulator if no container runs. After the last test, it releases the container.
void useEmulator() {
  AwsEmulatorContainer? container;
  setUpAll(() async {
    final acquired = await AwsEmulatorContainer.acquire();
    container = acquired.valueOrNull;
    if (container == null) fail('The AWS Emulator is not available: ${acquired.issuesOrNull?.first.hint}');
    emulator = container!.environment;
  });
  tearDownAll(() async => container?.release());
}

/// The credentials of the [emulator].
AwsCredentials get emulatorKeys => AwsCredentials.fromEnvironment(environment: emulator).valueOrNull!;

/// Gives a DynamoDB client of the [emulator]. The [clock] signs each call.
DynamoDbClient emulatorDynamo({DateTime Function()? clock, AwsCredentials? keys}) => DynamoDbClient(
  signer: SigV4(keys ?? emulatorKeys, region: 'us-east-1', service: 'dynamodb'),
  endpoint: AwsEndpoint.of(emulator, 'DYNAMODB')!,
  clock: clock,
  http: AwsEndpoint.httpClient(emulator).valueOrNull,
);

/// Makes the table of the [definition], and waits until the table and each index of it is `ACTIVE`.
///
/// DynamoDB makes a table in the state `CREATING`, and refuses each item until the table is `ACTIVE`.
Future<Checked<Object?>> createTable(DynamoDbClient client, Map<String, Object?> definition) async {
  final created = await client('CreateTable', definition);
  if (created is Fail) return created;
  for (var attempt = 0; attempt < 100; attempt++) {
    final described = await client('DescribeTable', {'TableName': definition['TableName']});
    if (described case Pass(value: {'Table': final Map<String, Object?> table})) {
      final indexes = (table['GlobalSecondaryIndexes'] as List<Object?>? ?? const []).cast<Map<String, Object?>>();
      if (table['TableStatus'] == 'ACTIVE' && indexes.every((index) => index['IndexStatus'] == 'ACTIVE')) {
        return created;
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  return Fail(Issues.single(const Unavailable(), hint: Because('The table ${definition['TableName']} is not ACTIVE.')));
}

/// Gives an S3 client of the [emulator]. The [clock] signs each call.
S3Client emulatorS3({DateTime Function()? clock, AwsCredentials? keys}) => S3Client(
  signer: SigV4(keys ?? emulatorKeys, region: 'us-east-1', service: 's3'),
  endpoint: AwsEndpoint.of(emulator, 'S3')!,
  pathStyle: true,
  clock: clock,
  http: AwsEndpoint.httpClient(emulator).valueOrNull,
);

/// Gives an SQS client of the [emulator].
SqsClient emulatorSqs() => SqsClient(
  signer: SigV4(emulatorKeys, region: 'us-east-1', service: 'sqs'),
  endpoint: AwsEndpoint.of(emulator, 'SQS')!,
  http: AwsEndpoint.httpClient(emulator).valueOrNull,
);

/// Gives an EventBridge client of the [emulator].
EventBridgeClient emulatorEvents() => EventBridgeClient(
  signer: SigV4(emulatorKeys, region: 'us-east-1', service: 'events'),
  endpoint: AwsEndpoint.of(emulator, 'EVENTBRIDGE')!,
  http: AwsEndpoint.httpClient(emulator).valueOrNull,
);

/// Gives an SNS client of the [emulator].
SnsClient emulatorSns() => SnsClient(
  signer: SigV4(emulatorKeys, region: 'us-east-1', service: 'sns'),
  endpoint: AwsEndpoint.of(emulator, 'SNS')!,
  http: AwsEndpoint.httpClient(emulator).valueOrNull,
);

/// Gives a Secrets Manager client of the [emulator].
SecretsManagerClient emulatorSecrets() => SecretsManagerClient(
  signer: SigV4(emulatorKeys, region: 'us-east-1', service: 'secretsmanager'),
  endpoint: AwsEndpoint.of(emulator, 'SECRETS_MANAGER')!,
  http: AwsEndpoint.httpClient(emulator).valueOrNull,
);

/// Gives a Parameter Store client of the [emulator].
ParameterStoreClient emulatorParameters() => ParameterStoreClient(
  signer: SigV4(emulatorKeys, region: 'us-east-1', service: 'ssm'),
  endpoint: AwsEndpoint.of(emulator, 'SSM')!,
  http: AwsEndpoint.httpClient(emulator).valueOrNull,
);

/// Gives an HTTP client that trusts the certificate authority of the [emulator], for a presigned URL.
HttpClient emulatorHttp() => AwsEndpoint.httpClient(emulator).valueOrNull!;
