import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/cadence_config.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

const shop = '''
app: package:shop_service/app.dart#buildShopApp
roots:
  tooling: package:shop_service/roots.dart#toolingRoot
  dev: package:shop_service/roots.dart#devRoot
environments:
  staging: { traces: s3://shop-traces/staging, region: ap-southeast-2 }
  prod: { replicas: 3 }
''';

List<String> lines(Checked<Object?> result) => [
  for (final issue in result.issuesOrNull!) '${issue.at.pointer} ${issue.code}',
];

void main() {
  group('FunctionRef', () {
    test('reads a library and a function', () {
      final ref = FunctionRef.parse(' package:shop_service/src/app.dart#buildShopApp ').valueOrNull!;
      expect(ref.library, Uri.parse('package:shop_service/src/app.dart'));
      expect((ref.name, ref.package), ('buildShopApp', 'shop_service'));
      expect('$ref', 'package:shop_service/src/app.dart#buildShopApp');
      expect(ref, FunctionRef(Uri.parse('package:shop_service/src/app.dart'), 'buildShopApp'));
    });

    test('reads a static member of a class', () {
      final ref = FunctionRef.parse('package:shop_service/shop_config.dart#ShopConfig.contract').valueOrNull!;
      expect(ref.name, 'ShopConfig.contract');
      expect(FunctionRef.parse('package:shop_service/a.dart#A.b.c').issuesOrNull, isNotNull);
    });

    for (final text in [
      'buildShopApp',
      'lib/app.dart#buildShopApp',
      'package:shop_service/app.dart',
      'package:shop_service/app.dart#build-app',
      'package:Shop/app.dart#build',
      'package:shop_service/app#build',
    ]) {
      test('refuses $text, which is not a reference', () {
        final issue = FunctionRef.parse(text).issuesOrNull!.single;
        expect(issue.code, 'cadence.invalid_format');
        expect(issue.params, {'format': 'pattern', 'name': 'function reference'});
      });
    }
  });

  group('CadenceConfig.parse', () {
    test('reads the app, the roots and the environments', () {
      final config = parseCadenceConfig(shop).valueOrNull!;
      expect(config.app.name, 'buildShopApp');
      expect(config.tooling.name, 'toolingRoot');
      expect(config.dev!.name, 'devRoot');
      expect(config.environments, {
        'staging': {'traces': 's3://shop-traces/staging', 'region': 'ap-southeast-2'},
        'prod': {'replicas': '3'},
      });
      expect('$config', startsWith('CadenceConfig(package:shop_service/app.dart#buildShopApp, tooling: '));
    });

    test('the dev root and the environments are optional', () {
      final config = parseCadenceConfig('''
app: package:shop_service/app.dart#buildShopApp
roots:
  tooling: package:shop_service/roots.dart#toolingRoot
''').valueOrNull!;
      expect(config.dev, isNull);
      expect(config.devAuth, isNull);
      expect(config.environments, isEmpty);
    });

    test('reads the authenticator of dev', () {
      final config = parseCadenceConfig('''
app: package:shop_service/app.dart#buildShopApp
roots:
  tooling: package:shop_service/roots.dart#toolingRoot
auth:
  dev: package:shop_service/roots.dart#devAuthenticator
''').valueOrNull!;
      expect(config.devAuth, FunctionRef(Uri.parse('package:shop_service/roots.dart'), 'devAuthenticator'));
      expect(config.localAuth, isNull);
    });

    test('reads the local authenticator', () {
      final local = parseCadenceConfig(
        'app: package:shop/app.dart#build\nroots: { tooling: package:shop/roots.dart#tooling }\n'
        'auth: { local: package:shop/roots.dart#localAuthenticator }',
      ).valueOrNull!;
      expect(local.localAuth, FunctionRef(Uri.parse('package:shop/roots.dart'), 'localAuthenticator'));
    });

    test('lists the problems of auth', () {
      expect(lines(parseCadenceConfig('app: 1\nroots: {}\nauth: { prod: x, dev: y }')), [
        '/app cadence.type_mismatch',
        '/roots/tooling cadence.required',
        '/auth/prod cadence.unknown_field',
        '/auth/dev cadence.invalid_format',
      ]);
      expect(lines(parseCadenceConfig('app: 1\nroots: {}\nauth: x')), contains('/auth cadence.type_mismatch'));
    });

    test('lists every problem at its path', () {
      final result = parseCadenceConfig('''
app: buildShopApp
roots:
  dev: 3
  test: package:shop_service/roots.dart#testRoot
environments:
  staging: [1, 2]
  prod: { region: { nested: true }, AWS_REGION: }
extra: true
''');
      expect(lines(result), [
        '/extra cadence.unknown_field',
        '/app cadence.invalid_format',
        '/roots/test cadence.unknown_field',
        '/roots/tooling cadence.required',
        '/roots/dev cadence.type_mismatch',
        '/environments/staging cadence.type_mismatch',
        '/environments/prod/region cadence.type_mismatch',
        '/environments/prod/AWS_REGION cadence.type_mismatch',
      ]);
    });

    test('a missing app and roots are required', () {
      expect(lines(parseCadenceConfig('environments: {}')), ['/app cadence.required', '/roots cadence.required']);
      expect(lines(parseCadenceConfig('app: 1\nroots: []\nenvironments: x')), [
        '/app cadence.type_mismatch',
        '/roots cadence.type_mismatch',
        '/environments cadence.type_mismatch',
      ]);
    });

    test('a file that is not a map, or not YAML, is one issue', () {
      expect(lines(parseCadenceConfig('- a\n- b')), [' cadence.type_mismatch']);
      final issue = parseCadenceConfig('app: [unclosed').issuesOrNull!.single;
      expect(issue.code, 'cadence.malformed');
      expect(issue.params['format'], 'yaml');
    });
  });

  group('CadenceConfig namespace', () {
    test('without the key, the namespace is null', () {
      expect(parseCadenceConfig(shop).valueOrNull!.namespace, isNull);
    });

    test('reads a lowercase name', () {
      expect(parseCadenceConfig('${shop}namespace: my_shop2\n').valueOrNull!.namespace, 'my_shop2');
    });

    test('refuses a name that is not lowercase, and a value that is not a text', () {
      expect(lines(parseCadenceConfig('${shop}namespace: My-Shop\n')), ['/namespace cadence.invalid_format']);
      expect(lines(parseCadenceConfig('${shop}namespace: 3\n')), ['/namespace cadence.type_mismatch']);
    });
  });

  group('CadenceConfig.load', () {
    late Directory dir;

    setUp(() async => dir = await Directory.systemTemp.createTemp('cadence_cli_'));
    tearDown(() => dir.delete(recursive: true));

    test('reads cadence.yaml in the directory', () async {
      await File('${dir.path}/cadence.yaml').writeAsString(shop);
      expect((await loadCadenceConfig(directory: dir)).valueOrNull!.app.name, 'buildShopApp');
    });

    test('a missing file is Required, with the reason', () async {
      final issue = (await loadCadenceConfig(directory: dir)).issuesOrNull!.single;
      expect(issue.code, 'cadence.required');
      expect((issue.hint! as Because).reason, contains('There is no cadence.yaml'));
    });
  });
}
