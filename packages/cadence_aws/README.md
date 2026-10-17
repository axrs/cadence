# cadence_aws

AWS stores for cadence: DynamoDB, S3 and CloudWatch. The package signs its requests with its own Signature
Version 4 code, and uses no AWS SDK.

## Credentials

`AwsCredentials.fromEnvironment()` reads `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` and `AWS_SESSION_TOKEN`.
`AwsCredentials.regionFromEnvironment()` reads `AWS_REGION`. AWS Lambda sets all of them. Each returns a
`Checked`, with one issue for each missing variable.

## Signatures

```dart
final signer = SigV4(credentials, region: 'eu-west-1', service: 'dynamodb');
final headers = signer.signHeaders(method: 'POST', url: endpoint, at: DateTime.now(), headers: {...}, body: body);

final s3 = SigV4(credentials, region: 'eu-west-1', service: 's3');
final url = s3.presign(method: 'PUT', url: objectUrl, at: DateTime.now(), expires: const Duration(minutes: 15));
```

The signer does no I/O and does not read the clock. The tests check it against the worked examples of the AWS
documentation.
