import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

typedef _Config = ({int port, Secret<String> token});

const _contract = ConfigContract<_Config>(name: 'TestConfig', read: _read);

Checked<_Config> _read(ObjectReader r) {
  final port = r.withDefault('PORT', const Integer(min: 1), 8080);
  final token = r.required('TOKEN', const SecretField(TextRule(minLength: 1)));
  return r.build(() => (port: port.value, token: token.value));
}

/// A source that fails, or throws if [throws] is `true`.
final class _Broken implements ConfigSource {
  const _Broken(this.name, {this.throws = false});

  @override
  final String name;

  final bool throws;

  @override
  Future<Checked<Map<String, String>>> read() async {
    if (throws) throw StateError('no network');
    return Fail(Issues.single(UpstreamFailed(name), at: IssuePath.root / 'config'));
  }
}

void main() {
  test('a later source replaces a variable of an earlier source', () async {
    final config = (await loadConfig(
      _contract,
      sources: const [
        ConfigSource.fixed({'PORT': '9000', 'TOKEN': 'from env'}),
        ConfigSource.fixed({'TOKEN': 'from secrets'}),
      ],
    )).valueOrNull!;
    expect((config.port, config.token.value), (9000, 'from secrets'));
  });

  test('the environment with a prefix gives only its variables, with no prefix', () async {
    const source = ConfigSource.environment({
      'SHOP_TOKEN': 't',
      'TOKEN': 'other',
      'SHOP_PORT': '81',
    }, prefix: 'SHOP_');
    expect((await source.read()).valueOrNull, {'TOKEN': 't', 'PORT': '81'});
    expect(source.name, 'environment SHOP_*');
    final config = (await loadConfig(_contract, sources: [source])).valueOrNull!;
    expect(config.port, 81);
  });

  test('a bad configuration gives every issue of the contract', () async {
    final issues = (await loadConfig(
      _contract,
      sources: const [
        ConfigSource.fixed({'PORT': '0'}),
      ],
    )).issuesOrNull!;
    expect([for (final issue in issues) issue.pointer], ['/config/PORT', '/config/TOKEN']);
  });

  test('a failed source gives the issues of each failed source, and not the missing variables', () async {
    final issues = (await loadConfig(
      _contract,
      sources: const [ConfigSource.fixed({}), _Broken('secrets'), _Broken('parameters', throws: true)],
    )).issuesOrNull!;
    expect([for (final issue in issues) issue.code], ['cadence.upstream_failed', 'cadence.unexpected']);
    expect('${issues.last.hint}', contains('parameters'));
  });
}
