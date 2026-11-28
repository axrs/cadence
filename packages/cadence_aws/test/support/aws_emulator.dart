import 'dart:io';

import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// The environment of a running AWS Emulator, or `null` if the tests do not use one.
///
/// Set `CADENCE_AWS_EMULATOR` to the folder of the port of the emulator, for example `~/.aws/emulator/9297`. The
/// emulator writes its endpoint, its credentials and its certificate authority to that folder at each start. The
/// result has the AWS SDK variables: `AWS_ENDPOINT_URL`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_REGION`
/// and `AWS_CA_BUNDLE`.
final Map<String, String>? emulator = _read(Platform.environment['CADENCE_AWS_EMULATOR']);

/// The reason to skip a test with no emulator, or `null`.
final String? noEmulator = emulator == null ? 'set CADENCE_AWS_EMULATOR to run' : null;

/// The credentials of the [emulator].
AwsCredentials get emulatorKeys => AwsCredentials.fromEnvironment(environment: emulator).valueOrNull!;

/// Gives a DynamoDB client of the [emulator]. The [clock] signs each call.
DynamoDbClient emulatorDynamo({DateTime Function()? clock, AwsCredentials? keys}) => DynamoDbClient(
  signer: SigV4(keys ?? emulatorKeys, region: 'us-east-1', service: 'dynamodb'),
  endpoint: AwsEndpoint.of(emulator!, 'DYNAMODB')!,
  clock: clock,
  http: AwsEndpoint.httpClient(emulator!).valueOrNull,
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
  endpoint: AwsEndpoint.of(emulator!, 'S3')!,
  pathStyle: true,
  clock: clock,
  http: AwsEndpoint.httpClient(emulator!).valueOrNull,
);

/// Gives an SQS client of the [emulator].
SqsClient emulatorSqs() => SqsClient(
  signer: SigV4(emulatorKeys, region: 'us-east-1', service: 'sqs'),
  endpoint: AwsEndpoint.of(emulator!, 'SQS')!,
  http: AwsEndpoint.httpClient(emulator!).valueOrNull,
);

/// Gives an EventBridge client of the [emulator].
EventBridgeClient emulatorEvents() => EventBridgeClient(
  signer: SigV4(emulatorKeys, region: 'us-east-1', service: 'events'),
  endpoint: AwsEndpoint.of(emulator!, 'EVENTBRIDGE')!,
  http: AwsEndpoint.httpClient(emulator!).valueOrNull,
);

/// Gives an SNS client of the [emulator].
SnsClient emulatorSns() => SnsClient(
  signer: SigV4(emulatorKeys, region: 'us-east-1', service: 'sns'),
  endpoint: AwsEndpoint.of(emulator!, 'SNS')!,
  http: AwsEndpoint.httpClient(emulator!).valueOrNull,
);

/// Gives a Secrets Manager client of the [emulator].
SecretsManagerClient emulatorSecrets() => SecretsManagerClient(
  signer: SigV4(emulatorKeys, region: 'us-east-1', service: 'secretsmanager'),
  endpoint: AwsEndpoint.of(emulator!, 'SECRETS_MANAGER')!,
  http: AwsEndpoint.httpClient(emulator!).valueOrNull,
);

/// Gives a Parameter Store client of the [emulator].
ParameterStoreClient emulatorParameters() => ParameterStoreClient(
  signer: SigV4(emulatorKeys, region: 'us-east-1', service: 'ssm'),
  endpoint: AwsEndpoint.of(emulator!, 'SSM')!,
  http: AwsEndpoint.httpClient(emulator!).valueOrNull,
);

/// Gives an HTTP client that trusts the certificate authority of the [emulator], for a presigned URL.
HttpClient emulatorHttp() => AwsEndpoint.httpClient(emulator!).valueOrNull!;

Map<String, String>? _read(String? folder) {
  if (folder == null || folder.isEmpty) return null;
  String? value(String file, String key) {
    for (final line in File('$folder/$file').readAsLinesSync()) {
      final parts = line.split('=');
      if (parts.length == 2 && parts.first.trim() == key) return parts.last.trim();
    }
    return null;
  }

  return {
    'AWS_ENDPOINT_URL': value('config', 'endpoint_url')!,
    'AWS_ACCESS_KEY_ID': value('emulator_credentials', 'aws_access_key_id')!,
    'AWS_SECRET_ACCESS_KEY': value('emulator_credentials', 'aws_secret_access_key')!,
    'AWS_REGION': 'us-east-1',
    'AWS_CA_BUNDLE': '$folder/ca.pem',
  };
}
