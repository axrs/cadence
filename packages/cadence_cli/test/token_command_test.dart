import 'dart:convert';
import 'dart:io';

import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/local_issuer_seed.dart';
import 'package:cadence_cli/src/token_command.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';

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

  Future<int> cli(List<String> arguments) => runCli(
    arguments,
    directory: dir,
    out: out,
    err: err,
    runner: FakeAppRunner(const Pass(<String, Object?>{})),
  );

  group('TokenOptions.tryParse', () {
    test('reads the subject, the scopes, the tenant and the time', () {
      final options = TokenOptions.tryParse([
        '--sub',
        'stf_1',
        '--scope',
        'refunds:write',
        '--scope=products:read products:write',
        '--tenant=t_42',
        '--expires-in',
        '30m',
      ])!;
      expect((options.subject, options.tenant, options.expiresIn), ('stf_1', 't_42', const Duration(minutes: 30)));
      expect(options.scopes, {'refunds:write', 'products:read', 'products:write'});
    });

    for (final (arguments, expiresIn) in [
      (['--sub', 'a'], const Duration(hours: 1)),
      (['--sub', 'a', '--expires-in', '7d'], const Duration(days: 7)),
      (['--sub', 'a', '--expires-in', '365d'], TokenOptions.maxExpiresIn),
    ]) {
      test('reads the time $expiresIn from $arguments', () {
        expect(TokenOptions.tryParse(arguments)!.expiresIn, expiresIn);
      });
    }

    for (final arguments in [
      <String>[],
      ['--scope', 'a'],
      ['--sub'],
      ['--sub='],
      ['--sub', 'a', '--sub', 'b'],
      ['--sub', 'a', '--expires-in', '1w'],
      ['--sub', 'a', '--expires-in', '99999999999999999999d'],
      ['--sub', 'a', '--expires-in', '200000000d'],
      ['--sub', 'a', '--expires-in', '366d'],
      ['--sub', 'a', '--json'],
    ]) {
      test('refuses $arguments', () {
        expect(TokenOptions.tryParse(arguments), isNull);
      });
    }
  });

  group('two tokens of cadence token', () {
    late String first;
    late String second;
    late LocalIssuer issuer;
    late JwkSet keys;
    late File seedFile;
    setUp(() async {
      expect(await cli(['token', '--sub', 'usr_publisher', '--scope', 'products:write', '--tenant', 't_1']), exitOk);
      first = out.toString().trim();
      out.clear();
      expect(await cli(['token', '--sub=usr_viewer']), exitOk);
      second = out.toString().trim();
      // The two commands use the same key, from .dart_tool/cadence/local_issuer.json.
      issuer = localIssuer((await localIssuerSeed(dir)).valueOrNull!);
      keys = JwkSet.parse(issuer.key.jwks).valueOrNull!;
      seedFile = File('${dir.path}/.dart_tool/cadence/local_issuer.json');
    });

    test('the local issuer accepts the first token, with its subject and its claims', () {
      final jwt = JwtVerifier(issuer.rules).verify(keys, first).valueOrNull!;
      expect(jwt.subject, 'usr_publisher');
      expect(
        jwt.claims,
        allOf(
          containsPair('scope', 'products:write'),
          containsPair('tenant', 't_1'),
          containsPair('iss', localIssuerUrl),
          containsPair('aud', localAudience),
        ),
      );
    });

    test('the local issuer accepts the second token, with the same key', () {
      expect(JwtVerifier(issuer.rules).verify(keys, second).valueOrNull!.subject, 'usr_viewer');
    });

    test('the seed file holds the seed of the issuer', () async {
      final file = jsonDecode(await seedFile.readAsString()) as Map<String, Object?>;
      expect(base64Url.decode(file['seed']! as String), (await localIssuerSeed(dir)).valueOrNull);
    });

    test('the folder of the seed has no inherited rule, so other users have no access', testOn: 'windows', () {
      final rules = Process.runSync('icacls', [seedFile.parent.path]).stdout as String;
      expect(rules, isNot(contains('(I)')));
      expect(rules, contains(Platform.environment['USERNAME']));
    });

    test('only the owner can read or write the seed', testOn: '!windows', () {
      expect(seedFile.statSync().mode & 0x1ff, 0x180);
    });
  });

  test('cadence token with arguments that are not correct gives 64', () async {
    expect(await cli(['token']), exitUsage);
    expect(await cli(['token', '--sub', 'a', '--expires-in', 'soon']), exitUsage);
    expect(await cli(['token', '--sub', 'a', '--expires-in', '99999999999999999999d']), exitUsage);
    expect(await cli(['token', '--sub', 'a', '--expires-in', '200000000d']), exitUsage);
    expect(out.toString(), isEmpty);
  });
}
