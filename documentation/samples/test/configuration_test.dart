@TestOn('vm')
library;

import 'dart:io';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_doc_samples/guides/configuration.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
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

  group('on the AWS Emulator', skip: _emulator == null ? 'set CADENCE_AWS_EMULATOR to run' : null, () {
    late Map<String, String> environment;

    Future<void> secret(String text) async {
      final id = 'notes/${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(1 << 30)}';
      final client = SecretsManagerClient.fromEnvironment(environment: _emulator).valueOrNull!;
      final created = await client('CreateSecret', {'Name': id, 'SecretString': text, 'ClientRequestToken': _token()});
      expect(created, isPass());
      environment = {...?_emulator, 'NOTES_SECRET_ID': id};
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

/// The environment of the AWS Emulator that `CADENCE_AWS_EMULATOR` names, or `null`.
///
/// The emulator writes its endpoint, its credentials and its certificate authority to that folder at each start.
final Map<String, String>? _emulator = () {
  final folder = Platform.environment['CADENCE_AWS_EMULATOR'];
  if (folder == null || folder.isEmpty) return null;
  String value(String file, String key) => File('$folder/$file')
      .readAsLinesSync()
      .map((line) => line.split('='))
      .firstWhere((parts) => parts.length == 2 && parts.first.trim() == key)
      .last
      .trim();
  return {
    'AWS_ENDPOINT_URL': value('config', 'endpoint_url'),
    'AWS_ACCESS_KEY_ID': value('emulator_credentials', 'aws_access_key_id'),
    'AWS_SECRET_ACCESS_KEY': value('emulator_credentials', 'aws_secret_access_key'),
    'AWS_REGION': 'us-east-1',
    'AWS_CA_BUNDLE': '$folder/ca.pem',
  };
}();

/// Gives a token of 32 hexadecimal digits. Secrets Manager needs it for each change of a secret.
String _token() => [for (var i = 0; i < 32; i++) Random().nextInt(16).toRadixString(16)].join();
