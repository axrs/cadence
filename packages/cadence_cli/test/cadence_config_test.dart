import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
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

    test('refuses a text that is not a reference', () {
      for (final text in [
        'buildShopApp',
        'lib/app.dart#buildShopApp',
        'package:shop_service/app.dart',
        'package:shop_service/app.dart#build-app',
        'package:Shop/app.dart#build',
        'package:shop_service/app#build',
      ]) {
        final issue = FunctionRef.parse(text).issuesOrNull!.single;
        expect(issue.code, 'cadence.invalid_format', reason: text);
        expect(issue.params, {'format': 'pattern', 'name': 'function reference'});
      }
    });
  });

  group('CadenceConfig.parse', () {
    test('reads the app, the roots and the environments', () {
      final config = CadenceConfig.parse(shop).valueOrNull!;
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
      final config = CadenceConfig.parse('''
app: package:shop_service/app.dart#buildShopApp
roots:
  tooling: package:shop_service/roots.dart#toolingRoot
''').valueOrNull!;
      expect(config.dev, isNull);
      expect(config.environments, isEmpty);
    });

    test('lists every problem at its path', () {
      final result = CadenceConfig.parse('''
app: buildShopApp
roots:
  dev: 3
  test: package:shop_service/roots.dart#testRoot
environments:
  staging: [1, 2]
  prod: { region: { nested: true } }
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
      ]);
    });

    test('a missing app and roots are required', () {
      expect(lines(CadenceConfig.parse('environments: {}')), ['/app cadence.required', '/roots cadence.required']);
      expect(lines(CadenceConfig.parse('app: 1\nroots: []\nenvironments: x')), [
        '/app cadence.type_mismatch',
        '/roots cadence.type_mismatch',
        '/environments cadence.type_mismatch',
      ]);
    });

    test('a file that is not a map, or not YAML, is one issue', () {
      expect(lines(CadenceConfig.parse('- a\n- b')), [' cadence.type_mismatch']);
      final issue = CadenceConfig.parse('app: [unclosed').issuesOrNull!.single;
      expect(issue.code, 'cadence.malformed');
      expect(issue.params['format'], 'yaml');
    });
  });

  group('CadenceConfig.load', () {
    late Directory dir;

    setUp(() async => dir = await Directory.systemTemp.createTemp('cadence_cli_'));
    tearDown(() => dir.delete(recursive: true));

    test('reads cadence.yaml in the directory', () async {
      await File('${dir.path}/cadence.yaml').writeAsString(shop);
      expect((await CadenceConfig.load(dir)).valueOrNull!.app.name, 'buildShopApp');
    });

    test('a missing file is Required, with the reason', () async {
      final issue = (await CadenceConfig.load(dir)).issuesOrNull!.single;
      expect(issue.code, 'cadence.required');
      expect((issue.hint! as Because).reason, contains('there is no cadence.yaml'));
    });
  });

  group('runCli', () {
    late Directory dir;

    setUp(() async => dir = await Directory.systemTemp.createTemp('cadence_cli_'));
    tearDown(() => dir.delete(recursive: true));

    test('reads the configuration, and gives 0', () async {
      await File('${dir.path}/cadence.yaml').writeAsString(shop);
      final out = StringBuffer();
      expect(await runCli(const [], directory: dir, out: out, err: StringBuffer()), exitOk);
      expect(out.toString(), contains('tooling: package:shop_service/roots.dart#toolingRoot'));
    });

    test('a configuration with problems writes each issue, and gives 78', () async {
      await File('${dir.path}/cadence.yaml').writeAsString('app: x');
      final err = StringBuffer();
      expect(await runCli(const [], directory: dir, out: StringBuffer(), err: err), exitConfig);
      expect(err.toString(), contains('cadence.yaml has problems. Issues: 2.'));
      expect(err.toString(), contains('  - cadence.invalid_format at /app: give package:'));
      expect(err.toString(), contains('  - cadence.required at /roots'));
    });
  });
}
