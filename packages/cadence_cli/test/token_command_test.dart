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

  group('TokenOptions.parse', () {
    test('reads the subject, the scopes, the tenant and the time', () {
      final options = TokenOptions.parse([
        '--sub',
        'stf_1',
        '--scope',
        'refunds:write',
        '--scope=products:read products:write',
        '--tenant=t_42',
        '--expires-in',
        '30m',
      ])!;
      expect(options.subject, 'stf_1');
      expect(options.scopes, {'refunds:write', 'products:read', 'products:write'});
      expect(options.tenant, 't_42');
      expect(options.expiresIn, const Duration(minutes: 30));
      expect(TokenOptions.parse(['--sub', 'a'])!.expiresIn, const Duration(hours: 1));
      expect(TokenOptions.parse(['--sub', 'a', '--expires-in', '7d'])!.expiresIn, const Duration(days: 7));
      expect(TokenOptions.parse(['--sub', 'a', '--expires-in', '365d'])!.expiresIn, TokenOptions.maxExpiresIn);
    });

    test('refuses arguments that are not correct', () {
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
        expect(TokenOptions.parse(arguments), isNull, reason: '$arguments');
      }
    });
  });

  test('writes a token that the local issuer of the service accepts', () async {
    expect(await cli(['token', '--sub', 'usr_publisher', '--scope', 'products:write', '--tenant', 't_1']), exitOk);
    final first = out.toString().trim();
    out.clear();
    expect(await cli(['token', '--sub=usr_viewer']), exitOk);
    final second = out.toString().trim();

    // The two commands use the same key, from .dart_tool/cadence/local_issuer.json.
    final seed = (await localIssuerSeed(dir)).valueOrNull!;
    final issuer = localIssuer(seed);
    final keys = JwkSet.parse(issuer.key.jwks).valueOrNull!;
    final jwt = JwtVerifier(issuer.rules).verify(keys, first).valueOrNull!;
    expect(jwt.subject, 'usr_publisher');
    expect(jwt.claims, containsPair('scope', 'products:write'));
    expect(jwt.claims, containsPair('tenant', 't_1'));
    expect(jwt.claims, containsPair('iss', localIssuerUrl));
    expect(jwt.claims, containsPair('aud', localAudience));
    expect(JwtVerifier(issuer.rules).verify(keys, second).valueOrNull!.subject, 'usr_viewer');
    final seedFile = File('${dir.path}/.dart_tool/cadence/local_issuer.json');
    final file = jsonDecode(await seedFile.readAsString());
    expect(base64Url.decode((file as Map<String, Object?>)['seed']! as String), seed);
    if (Platform.isWindows) {
      // The folder has no inherited rule, so the rules of a parent folder do not give access to other users.
      final rules = Process.runSync('icacls', [seedFile.parent.path]).stdout as String;
      expect(rules, isNot(contains('(I)')));
      expect(rules, contains(Platform.environment['USERNAME']));
    } else {
      // Only the owner can read or write the seed.
      expect(seedFile.statSync().mode & 0x1ff, 0x180);
    }
  });

  test('cadence token with arguments that are not correct gives 64', () async {
    expect(await cli(['token']), exitUsage);
    expect(await cli(['token', '--sub', 'a', '--expires-in', 'soon']), exitUsage);
    expect(await cli(['token', '--sub', 'a', '--expires-in', '99999999999999999999d']), exitUsage);
    expect(await cli(['token', '--sub', 'a', '--expires-in', '200000000d']), exitUsage);
    expect(out.toString(), isEmpty);
  });
}
