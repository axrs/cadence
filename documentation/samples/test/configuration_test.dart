@TestOn('vm')
library;

import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_aws/testing.dart';
import 'package:cadence_doc_samples/guides/configuration.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cadence_lambda_test/cadence_lambda_test.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  // #docregion test
  test('the contract gives the defaults, and every bad variable at once', () async {
    final config = NotesConfig.contract.parse({'DATABASE_PASSWORD': 'correct horse', 'TAGS': 'a,b'}).valueOrNull!;
    expect((config.port, config.timeout), (8080, const Duration(seconds: 2)));
    expect(config.tags, ['a', 'b']);
    expect('${config.databasePassword}', '***');

    final bad = NotesConfig.contract.parse({'PORT': '80a', 'TIMEOUT_MS': '0'});
    expect(bad, isFail(hasIssue(code: 'cadence.type_mismatch', pointer: '/config/PORT')));
    expect(bad, isFail(hasIssue(code: 'cadence.required', pointer: '/config/DATABASE_PASSWORD')));
    expect(bad.issuesOrNull, hasLength(3));
  });

  test('a later source replaces a variable of an earlier source', () async {
    final config = await loadConfig(
      NotesConfig.contract,
      sources: const [
        ConfigSource.fixed({'PORT': '9000', 'DATABASE_PASSWORD': 'from the environment'}),
        ConfigSource.fixed({'DATABASE_PASSWORD': 'from the secret'}),
      ],
    );
    expect(config.valueOrNull?.databasePassword.value, 'from the secret');
  });
  // #enddocregion test

  group('on the AWS Emulator', skip: awsEmulatorSkip, () {
    late Map<String, String> emulator;
    late Map<String, String> environment;
    AwsEmulatorContainer? container;

    setUpAll(() async {
      final acquired = await AwsEmulatorContainer.acquire();
      container = acquired.valueOrNull;
      if (container == null) fail('The AWS Emulator is not available: ${acquired.issuesOrNull?.first.hint}');
      emulator = container!.environment;
    });
    tearDownAll(() async => container?.release());

    Future<void> secret(String text) async {
      final id = 'notes/${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(1 << 30)}';
      final client = SecretsManagerClient.fromEnvironment(environment: emulator).valueOrNull!;
      final created = await client('CreateSecret', {'Name': id, 'SecretString': text, 'ClientRequestToken': _token()});
      expect(created, isPass());
      environment = {...emulator, 'NOTES_SECRET_ID': id};
    }

    test('init reads the secret, and the function serves the notes', () async {
      await secret('{"DATABASE_PASSWORD": "correct horse"}');
      final api = MkRuntimeApi()..enqueue(await MkEvents.apiGatewayV2(MkRequest.get('/notes/nte_1')));
      await serveNotesWithSecrets(LambdaRuntime(api), environment);
      expect(api.takeResponse(), isPass(containsPair('statusCode', 200)));
    });

    test('a secret with no DATABASE_PASSWORD goes to /init/error, and the function serves nothing', () async {
      await secret('{"PASSWORD": "correct horse"}');
      final api = MkRuntimeApi()..enqueue(await MkEvents.apiGatewayV2(MkRequest.get('/notes/nte_1')));
      expect(await serveNotesWithSecrets(LambdaRuntime(api), environment), isFail());
      expect(api.log, contains('POST /init/error'));
      expect(api.takeInitError().valueOrNull!.message, contains('/config/DATABASE_PASSWORD'));
      expect(api.takeResponse(), isFail());
    });
  });
}

/// Gives a token of 32 hexadecimal digits. Secrets Manager needs it for each change of a secret.
String _token() => [for (var i = 0; i < 32; i++) Random().nextInt(16).toRadixString(16)].join();
