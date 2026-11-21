@TestOn('vm')
library;

import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/aws_emulator.dart';

typedef _Config = ({int port, Secret<String> password, bool debug});

const _contract = ConfigContract<_Config>(name: 'TestConfig', read: _read);

Checked<_Config> _read(ObjectReader r) {
  final port = r.withDefault('PORT', const Integer(min: 0), 8080);
  final password = r.required('DATABASE_PASSWORD', const SecretField(TextRule(minLength: 1)));
  final debug = r.withDefault('DEBUG', const Flag(), false);
  return r.build(() => (port: port.value, password: password.value, debug: debug.value));
}

/// Gives a name that no other run of the tests uses.
String _unique(String name) => '$name-${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(1 << 30)}';

/// Gives a token of 32 hexadecimal digits for a call that changes a secret.
String _token() => [for (var i = 0; i < 32; i++) Random().nextInt(16).toRadixString(16)].join();

void main() {
  test('a missing variable of the environment gives every issue at once', () async {
    final issues = (await const SecretsManagerSource('app', environment: {}).read()).issuesOrNull!;
    expect(
      [for (final issue in issues) '${issue.pointer}'.split('/').last],
      containsAll(['AWS_ACCESS_KEY_ID', 'AWS_SECRET_ACCESS_KEY', 'AWS_REGION']),
    );
  });

  group('on the AWS Emulator', skip: noEmulator, () {
    late SecretsManagerClient client;
    setUp(() => client = emulatorSecrets());

    Future<String> create(String text) async {
      final name = _unique('cadence/test');
      final created = await client('CreateSecret', {
        'Name': name,
        'SecretString': text,
        'ClientRequestToken': _token(),
      });
      expect(created, isA<Pass<Object?>>(), reason: '${(created.issuesOrNull?.first.kind as UpstreamFailed?)?.cause}');
      return name;
    }

    test('a JSON object gives one variable for each key, and a later source wins', () async {
      final name = await create('{"DATABASE_PASSWORD": "hunter2", "PORT": 9000, "DEBUG": true, "TAGS": ["a"]}');
      final source = SecretsManagerSource(name, client: client);
      expect((await source.read()).valueOrNull, {
        'DATABASE_PASSWORD': 'hunter2',
        'PORT': '9000',
        'DEBUG': 'true',
        'TAGS': '["a"]',
      });
      final config = (await loadConfig(
        _contract,
        sources: [
          const ConfigSource.fixed({'PORT': '1', 'DATABASE_PASSWORD': 'old'}),
          source,
        ],
      )).valueOrNull!;
      expect((config.port, config.password.value, config.debug), (9000, 'hunter2', true));
      expect('$config', isNot(contains('hunter2')));
    });

    test('a text gives the one variable that the source names', () async {
      final name = await create('hunter2');
      expect((await SecretsManagerSource(name, client: client, variable: 'DATABASE_PASSWORD').read()).valueOrNull, {
        'DATABASE_PASSWORD': 'hunter2',
      });
      final issues = (await SecretsManagerSource(name, client: client).read()).issuesOrNull!;
      expect(issues.first.code, 'cadence.upstream_failed');
      expect('${issues.first.hint}', contains('variable:'));
    });

    test('the source reads the current version, after a rotation too', () async {
      final name = await create('{"DATABASE_PASSWORD": "first"}');
      final put = await client('PutSecretValue', {
        'SecretId': name,
        'SecretString': '{"DATABASE_PASSWORD": "second"}',
        'ClientRequestToken': _token(),
      });
      expect(put, isA<Pass<Object?>>(), reason: '$put');
      expect((await SecretsManagerSource(name, client: client).read()).valueOrNull, {'DATABASE_PASSWORD': 'second'});
    });

    test('a missing secret fails the load, and the contract does not report the missing variables', () async {
      final issues = (await loadConfig(
        _contract,
        sources: [SecretsManagerSource(_unique('cadence/missing'), client: client)],
      )).issuesOrNull!;
      expect([for (final issue in issues) issue.code], ['cadence.upstream_failed']);
      expect('${(issues.first.kind as UpstreamFailed).cause}', contains('ResourceNotFoundException'));
    });
  });
}
