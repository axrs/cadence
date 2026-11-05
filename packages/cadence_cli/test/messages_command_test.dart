import 'dart:convert';
import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';

void main() {
  late Directory dir;
  late StringBuffer out;
  late StringBuffer err;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_messages_');
    out = StringBuffer();
    err = StringBuffer();
    await File('${dir.path}/cadence.yaml').writeAsString(shop);
  });
  tearDown(() => dir.delete(recursive: true));

  Future<int> cli(List<String> arguments, [Map<String, Object?>? result]) => runCli(
    arguments,
    directory: dir,
    out: out,
    err: err,
    runner: FakeAppRunner(
      Pass(
        result ??
            {
              'issues': <Object?>[],
              'kinds': {'shop.sku_taken': 409, 'shop.out_of_stock': 422},
            },
      ),
    ),
  );

  Map<String, Object?> written([String path = messagesFilePath]) =>
      jsonDecode(File('${dir.path}/$path').readAsStringSync()) as Map<String, Object?>;

  test('writes each key of cadence, and the title of the status of each domain kind', () async {
    expect(await cli(['messages', 'init']), exitOk, reason: '$err');
    final file = written();
    expect(file['required'], 'Required');
    expect(file['payloadTooLarge'], {'one': 'Must be at most {n} byte', 'other': 'Must be at most {n} bytes'});
    expect(file['title404'], 'The resource was not found');
    expect(file['shop'], {
      'sku_taken': 'The request conflicts with the current state',
      'out_of_stock': 'The request cannot be processed',
    });
    expect('$out', contains('2 domain kind(s)'));
    expect('$out', contains('namespaces: true and string_interpolation: braces'));
  });

  test('does not write a file that exists, except with --force', () async {
    final file = File('${dir.path}/$messagesFilePath');
    await file.parent.create(recursive: true);
    await file.writeAsString('{}');
    expect(await cli(['messages', 'init']), exitProblem);
    expect('$err', contains('Give --force'));
    expect(file.readAsStringSync(), '{}');
    expect(await cli(['messages', 'init', '--force']), exitOk);
    expect(written(), containsPair('required', 'Required'));
  });

  test('writes to the path of --out', () async {
    expect(await cli(['messages', 'init', '--out', 'i18n/errors_en.i18n.json']), exitOk);
    expect(written('i18n/errors_en.i18n.json'), containsPair('required', 'Required'));
  });

  test('refuses a code of a domain kind that is the same as a key of cadence', () async {
    final result = {
      'issues': <Object?>[],
      'kinds': {'required': 400},
    };
    expect(await cli(['messages', 'init'], result), exitProblem);
    expect('$err', contains('The code required is the same as a key'));
    expect(File('${dir.path}/$messagesFilePath').existsSync(), isFalse);
  });

  test('writes no file if the app does not build', () async {
    final result = {
      'issues': [
        {'code': 'cadence.required', 'pointer': '/settings/work', 'message': 'work: required'},
      ],
    };
    expect(await cli(['messages', 'init'], result), exitProblem);
    expect('$err', contains('so there is no file'));
  });

  test('writes the domain kinds of the example shop', tags: 'e2e', () async {
    final service = shopDirectory.absolute;
    final config = (await CadenceConfig.load(service)).valueOrNull!;
    const path = '.dart_tool/cadence/messages_test_en.i18n.json';
    final file = File('${service.path}/$path');
    addTearDown(() async {
      if (file.existsSync()) await file.delete();
    });
    final code = await messagesInit(
      config,
      directory: service,
      runner: const DartAppRunner(),
      out: out,
      err: err,
      path: path,
      force: true,
    );
    expect(code, exitOk, reason: '$err');
    final entries = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    expect(entries['required'], 'Required');
    expect(entries['shop'], isA<Map<String, Object?>>().having((map) => map.keys, 'keys', isNotEmpty));
  });

  test('needs init, and --out needs a value', () async {
    expect(await cli(['messages']), exitUsage);
    expect(await cli(['messages', 'init', '--out']), exitUsage);
    expect(await cli(['messages', 'init', '--json']), exitUsage);
  });
}
