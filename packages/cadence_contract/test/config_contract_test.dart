import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// The configuration of a test service.
final class ServiceConfig {
  const ServiceConfig({required this.port, required this.debug, required this.hosts, required this.password});

  final int port;
  final bool debug;
  final List<String> hosts;
  final Secret<String> password;

  static const contract = ConfigContract<ServiceConfig>(name: 'ServiceConfig', read: _read);

  static Checked<ServiceConfig> _read(ObjectReader r) {
    final port = r.withDefault('PORT', const Integer(min: 1, max: 65535), 8080);
    final debug = r.withDefault('DEBUG', const Flag(), false);
    final hosts = r.required('HOSTS', const Many(TextRule(minLength: 1), minItems: 1, csv: true));
    final password = r.required('DATABASE_PASSWORD', const SecretField(TextRule(minLength: 8)));
    return r.build(
      () => ServiceConfig(port: port.value, debug: debug.value, hosts: hosts.value, password: password.value),
    );
  }

  @override
  String toString() => 'ServiceConfig(port: $port, password: $password)';
}

void main() {
  test('a text becomes the type of its rule, a default fills a missing variable, and other variables are ignored', () {
    final config = ServiceConfig.contract.parse({
      'HOSTS': 'a.example, b.example',
      'DATABASE_PASSWORD': 'correct horse',
      'HOME': '/root',
      'DEBUG': 'true',
    }).valueOrNull!;
    expect((config.port, config.debug), (8080, true));
    expect(config.hosts, ['a.example', 'b.example']);
    expect(config.password.value, 'correct horse');
  });

  test('every missing or bad variable is an issue at /config/<NAME>, all at once', () {
    final issues = ServiceConfig.contract.parse({'PORT': '80a', 'DEBUG': 'maybe'}).issuesOrNull!;
    expect(
      {for (final issue in issues) issue.pointer: issue.code},
      {
        '/config/PORT': 'cadence.type_mismatch',
        '/config/DEBUG': 'cadence.type_mismatch',
        '/config/HOSTS': 'cadence.required',
        '/config/DATABASE_PASSWORD': 'cadence.required',
      },
    );
  });

  test('a secret is not in a string, and its issue does not keep the received value', () {
    final config = ServiceConfig.contract.parse({'HOSTS': 'a', 'DATABASE_PASSWORD': 'correct horse'}).valueOrNull!;
    expect('$config', 'ServiceConfig(port: 8080, password: ***)');
    final [issue] = ServiceConfig.contract.parse({'HOSTS': 'a', 'DATABASE_PASSWORD': 'short'}).issuesOrNull!.toList();
    expect(issue.pointer, '/config/DATABASE_PASSWORD');
    expect(issue.received, isA<Redacted>());
    expect('$issue', isNot(contains('short')));
  });

  test('the description has the name of the configuration, and marks a secret sensitive', () {
    final description = ServiceConfig.contract.describe();
    expect(description.name, 'ServiceConfig');
    expect(description.children['DATABASE_PASSWORD']!.constraints['sensitive'], isTrue);
    expect(description.children['PORT']!.constraints['default'], 8080);
  });
}
