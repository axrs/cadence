import 'dart:convert';
import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/config_command.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';

const _withConfig = '${shop}config: package:shop_service/shop_config.dart#ShopConfig.contract\n';

const _result = {
  'name': 'ShopConfig',
  'variables': [
    {
      'name': 'PORT',
      'type': 'integer',
      'required': false,
      'secret': false,
      'default': 8080,
      'rules': {'minimum': 0, 'maximum': 65535},
    },
    {
      'name': 'SHOP_LOG_FORMAT',
      'type': 'string',
      'required': false,
      'secret': false,
      'rules': {
        'enum': ['jsonl', 'text'],
      },
    },
    {'name': 'TOKEN', 'type': 'string', 'required': true, 'secret': true, 'default': 'x', 'rules': <String, Object?>{}},
  ],
};

void main() {
  late Directory dir;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_cli_');
    out = StringBuffer();
    err = StringBuffer();
  });
  tearDown(() => dir.delete(recursive: true));

  Future<int> cli(String yaml, List<String> arguments, FakeAppRunner runner) async {
    await File('${dir.path}/cadence.yaml').writeAsString(yaml);
    return runCli(arguments, directory: dir, out: out, err: err, runner: runner);
  }

  test('reads the contract that config names, and writes a table with no default of a secret', () async {
    final runner = FakeAppRunner(const Pass(_result));
    expect(await cli(_withConfig, const ['config'], runner), exitOk, reason: '$err');
    final (name, source) = runner.runs.single;
    expect(name, 'config');
    expect(source, contains("import 'package:shop_service/shop_config.dart' as config_library;"));
    expect(source, contains('config_library.ShopConfig.contract;'));
    expect('$out'.split('\n'), [
      'ShopConfig: 3 variable(s).',
      'NAME             TYPE     REQUIRED  DEFAULT  SECRET  RULES',
      'PORT             integer  no        8080     no      minimum 0, maximum 65535',
      'SHOP_LOG_FORMAT  string   no                 no      enum jsonl|text',
      'TOKEN            string   yes                yes     ',
      '',
    ]);
  });

  test('--json writes the variables', () async {
    expect(await cli(_withConfig, const ['config', '--json'], FakeAppRunner(const Pass(_result))), exitOk);
    expect(jsonDecode('$out'), _result['variables']);
  });

  test('a cadence.yaml with no config, or a reference that is not a contract, gives the exit code 78', () async {
    expect(await cli(shop, const ['config'], FakeAppRunner(const Pass(_result))), exitConfig);
    expect('$err', contains('has no config'));
    err.clear();
    final wrong = FakeAppRunner(const Pass({'error': 'package:a/a.dart#b is int, not a ConfigContract'}));
    expect(await cli(_withConfig, const ['config'], wrong), exitConfig);
    expect('$err', contains('not a ConfigContract'));
  });

  test('a config that is not a reference is an issue of cadence.yaml', () async {
    expect(await cli('${shop}config: ShopConfig\n', const ['config'], FakeAppRunner(const Pass(_result))), exitConfig);
    expect('$err', contains('/config'));
  });

  test(
    'lists the variables of the shop with dart run',
    () async {
      final config = CadenceConfig.parse(_withConfig).valueOrNull!;
      final code = await configVariables(
        config,
        directory: shopDirectory,
        runner: const DartAppRunner(),
        out: out,
        err: err,
      );
      expect(code, exitOk, reason: '$err');
      final lines = '$out'.split('\n');
      expect(lines.first, 'ShopConfig: 8 variable(s).');
      expect(lines, contains(matches(RegExp(r'^PORT +integer +no +8080 +no +minimum 0, maximum 65535$'))));
      expect(lines, contains(matches(RegExp(r'^DATABASE_URL +string +no +yes +minLength 1$'))));
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
