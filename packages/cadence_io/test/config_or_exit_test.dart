import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:test/test.dart';

/// The code of a call of `exit` in a test.
// The test catches this exception. It does not leave the test.
// ignore: prefer-public-exception-classes
final class _Exited implements Exception {
  const _Exited(this.code);

  final int code;

  @override
  String toString() => '_Exited: exit($code)';
}

Never _exit(int code) => throw _Exited(code);

const _contract = ConfigContract<({int port, Secret<String> token})>(name: 'TestConfig', read: _read);

Checked<({int port, Secret<String> token})> _read(ObjectReader r) {
  final port = r.required('PORT', const Integer(min: 1));
  final token = r.required('TOKEN', const SecretField(TextRule(minLength: 8)));
  return r.build(() => (port: port.value, token: token.value));
}

void main() {
  test('a correct configuration gives its value, and writes nothing', () {
    final errors = StringBuffer();
    final config = configOrExit(_contract.parse({'PORT': '80', 'TOKEN': 'long enough'}), err: errors, exit: _exit);
    expect(config.port, 80);
    expect('$errors', isEmpty);
  });

  test('a bad configuration writes each issue, with no secret, and exits with 78', () {
    final errors = StringBuffer();
    expect(
      () => configOrExit(_contract.parse({'PORT': '80a', 'TOKEN': 'short'}), err: errors, exit: _exit),
      throwsA(isA<_Exited>().having((exited) => exited.code, 'code', configExitCode)),
    );
    final text = '$errors';
    expect(text, startsWith('The configuration is not correct. Issues: 2.'));
    expect(text, allOf(contains('/config/PORT'), contains('/config/TOKEN'), isNot(contains('short'))));
  });
}
