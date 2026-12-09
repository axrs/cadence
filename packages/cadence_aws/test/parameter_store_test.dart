@TestOn('vm')
library;

import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/aws_emulator.dart';

/// Gives a path that no other run of the tests uses.
String _unique() => '/cadence-test/${DateTime.now().microsecondsSinceEpoch}-${Random().nextInt(1 << 30)}';

void main() {
  test('a missing variable of the environment gives every issue at once', () async {
    final issues = (await const ParameterStoreSource.path('/app/', environment: {}).read()).issuesOrNull!;
    expect(
      issues.map((issue) => '${issue.pointer}'.split('/').last),
      containsAll(['AWS_ACCESS_KEY_ID', 'AWS_SECRET_ACCESS_KEY', 'AWS_REGION']),
    );
  });

  group('on the AWS Emulator', skip: noEmulator, () {
    useEmulator();
    late ParameterStoreClient client;
    late String root;

    Future<void> put(String name, String value, {String type = 'String'}) async {
      final put = await client('PutParameter', {'Name': '$root/$name', 'Value': value, 'Type': type});
      expect(put, isA<Pass<Object?>>(), reason: '${(put.issuesOrNull?.first.kind as UpstreamFailed?)?.cause}');
    }

    setUp(() async {
      client = emulatorParameters();
      root = _unique();
      await put('PORT', '9000');
      await put('DATABASE_URL', 'postgres://shop:hunter2@db/shop', type: 'SecureString');
      await put('db/POOL', '4');
      // 12 parameters need two pages of 10.
      for (var i = 0; i < 10; i++) {
        await put('EXTRA_$i', '$i');
      }
    });

    test('a path gives each parameter under it, decrypted, on each page', () async {
      final read = (await ParameterStoreSource.path('$root/', client: client).read()).valueOrNull!;
      expect(read, containsPair('PORT', '9000'));
      expect(read, containsPair('DATABASE_URL', 'postgres://shop:hunter2@db/shop'));
      expect(read.keys, isNot(contains('db/POOL')));
      expect(read, hasLength(12));
      final deep = (await ParameterStoreSource.path(root, recursive: true, client: client).read()).valueOrNull!;
      expect(deep, containsPair('db/POOL', '4'));
    });

    test('names give the variables of the map, and a missing parameter fails the source', () async {
      final source = ParameterStoreSource.names({
        'PORT': '$root/PORT',
        'API_PORT': '$root/PORT',
        'DATABASE_URL': '$root/DATABASE_URL',
      }, client: client);
      expect((await source.read()).valueOrNull, {
        'PORT': '9000',
        'API_PORT': '9000',
        'DATABASE_URL': 'postgres://shop:hunter2@db/shop',
      });
      final missing = (await ParameterStoreSource.names({
        'PORT': '$root/PORT',
        'X': '$root/NONE',
      }, client: client).read()).issuesOrNull!;
      expect('${(missing.first.kind as UpstreamFailed).cause}', contains('$root/NONE'));
    });

    test('loadConfig reads a source of the parameters', () async {
      const contract = ConfigContract<int>(name: 'Port', read: _port);
      final config = await loadConfig(contract, sources: [ParameterStoreSource.path('$root/', client: client)]);
      expect(config.valueOrNull, 9000);
    });
  });
}

Checked<int> _port(ObjectReader r) {
  final port = r.required('PORT', const Integer(min: 0));
  return r.build(() => port.value);
}
