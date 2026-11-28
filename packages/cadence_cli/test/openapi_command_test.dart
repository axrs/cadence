import 'dart:convert';
import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/app_runner.dart';
import 'package:cadence_cli/src/openapi_command.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';
import 'support/shop_snapshot.dart';

void main() {
  late Directory dir;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_cli_');
    await File('${dir.path}/cadence.yaml').writeAsString(shop);
    out = StringBuffer();
    err = StringBuffer();
  });
  tearDown(() => dir.delete(recursive: true));

  Future<int> cli(List<String> arguments, FakeAppRunner runner) =>
      runCli(arguments, directory: dir, out: out, err: err, runner: runner);

  FakeAppRunner export({List<String> versions = const ['1']}) => FakeAppRunner(
    Pass({
      'issues': const <Object?>[],
      'mediaTypes': const ['application/json', 'application/cbor'],
      'routes': const [
        {
          'endpoint': 'CreateProduct',
          'authentication': 'required',
          'scopes': ['products:write'],
        },
      ],
      'versions': {for (final version in versions) version: shopSnapshot()},
    }),
  );

  test('runs the export runner, which makes the snapshot of each version and gives the media types', () async {
    final runner = export();
    await cli(const ['openapi'], runner);
    final (name, source) = runner.runs.single;
    expect(name, 'openapi');
    expect(source, contains("import 'package:cadence_test/cadence_test.dart';"));
    expect(source, contains('codec.mediaType.essence'));
    expect(source, contains("'routes': app.describe().toData()['routes']"));
    expect(
      source,
      contains('contractSnapshot(app.routes, version: version, effects: app.effectRegistry, namespace: app.namespace)'),
    );
  });

  test('with one version, writes its document, with the package of the app as the title', () async {
    expect(await cli(const ['openapi'], export()), exitOk);
    final document = jsonDecode(out.toString()) as Map<String, Object?>;
    expect(document['openapi'], '3.1.0');
    expect(document['info'], {'title': 'shop_service', 'version': '1'});
    expect(document.toString(), contains('application/problem+cbor'));
  });

  test('the security comes from the routes, and --server gives the base URL', () async {
    expect(await cli(const ['openapi', '--server', 'https://shop.example'], export()), exitOk);
    final document = jsonDecode(out.toString()) as Map<String, Object?>;
    expect(document['servers'], [
      {'url': 'https://shop.example'},
    ]);
    final create = ((document['paths']! as Map)['/products'] as Map)['post'] as Map;
    expect(create['security'], [
      {
        'bearer': ['products:write'],
      },
    ]);
  });

  test('with two versions, writes an object with the document of each version', () async {
    expect(await cli(const ['openapi'], export(versions: ['1', '2'])), exitOk);
    final documents = jsonDecode(out.toString()) as Map<String, Object?>;
    expect(documents.keys, ['1', '2']);
    expect(((documents['2']! as Map)['info'] as Map)['version'], '2');
  });

  test('with --api-version, writes the document of that version only', () async {
    expect(await cli(const ['openapi', '--api-version', '2'], export(versions: ['1', '2'])), exitOk);
    expect((jsonDecode(out.toString()) as Map)['info'], {'title': 'shop_service', 'version': '2'});
    expect(err.toString(), isEmpty);
  });

  test('the old option --version still works for one version, and writes a hint that names --api-version', () async {
    expect(await cli(const ['openapi', '--version', '2'], export(versions: ['1', '2'])), exitOk);
    expect((jsonDecode(out.toString()) as Map)['info'], {'title': 'shop_service', 'version': '2'});
    expect(
      err.toString(),
      'cadence: cadence openapi --version is now cadence openapi --api-version. The old spelling works for one more '
      'version only.\n',
    );
  });

  test('with a version that the app does not have, names the versions, and gives 1', () async {
    expect(await cli(const ['openapi', '--api-version=3'], export(versions: ['1', '2'])), exitProblem);
    expect(err.toString(), contains('The app has no version 3. The versions are: 1, 2.'));
  });

  test('with --out, writes each document to a file, with the version in the name if there are two', () async {
    final file = '${dir.path}/openapi.json';
    expect(await cli(['openapi', '--out', file], export()), exitOk);
    expect((jsonDecode(File(file).readAsStringSync()) as Map)['openapi'], '3.1.0');
    expect(await cli(['openapi', '--out', file], export(versions: ['1', '2'])), exitOk);
    expect(File('${dir.path}/openapi.v1.json').existsSync(), isTrue);
    expect(File('${dir.path}/openapi.v2.json').existsSync(), isTrue);
  });

  test('versionedPath puts the version before the extension', () {
    expect(versionedPath('out/openapi.json', '2'), 'out/openapi.v2.json');
    expect(versionedPath(r'out.d\openapi', '2'), r'out.d\openapi.v2');
    expect(versionedPath('.openapi', '2'), '.openapi.v2');
  });

  test('if the app does not build, lists every issue, and gives 1', () async {
    final runner = FakeAppRunner(
      const Pass({
        'issues': [
          {'code': 'cadence.required', 'pointer': '/routes/GetProduct', 'reason': 'a'},
        ],
      }),
    );
    expect(await cli(const ['openapi'], runner), exitProblem);
    expect(err.toString(), contains('  - cadence.required at /routes/GetProduct: a'));
  });

  for (final arguments in [
    ['openapi', '--api-version'],
    ['openapi', '--json'],
    ['openapi', '--out', 'a', '--out', 'b'],
    ['openapi', '--server'],
  ]) {
    test('${arguments.join(' ')} is a wrong use, and gives 64', () async {
      expect(await cli(arguments, export()), exitUsage);
    });
  }

  test('the real export runner gives the snapshots of the example shop', tags: 'e2e', () async {
    final config = (await CadenceConfig.load(directory: shopDirectory) as Pass<CadenceConfig>).value;
    final result = await const DartAppRunner().run('openapi_test', exportRunnerSource(config), shopDirectory);
    final value = (result as Pass<Map<String, Object?>>).value;
    expect(value['mediaTypes'], contains('application/json'));
    expect((value['versions']! as Map).keys, contains('1'));
  }, timeout: const Timeout(Duration(minutes: 3)));
}
