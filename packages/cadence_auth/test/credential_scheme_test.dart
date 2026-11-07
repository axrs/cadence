import 'package:cadence_auth/src/credential_scheme.dart';
import 'package:test/test.dart';

void main() {
  test('gives the credential after the scheme, and ignores the case of the scheme', () {
    expect(credentialOf('Bearer a.b.c', 'bearer'), 'a.b.c');
    expect(credentialOf('  BASIC   dXNlcg==  ', 'basic'), 'dXNlcg==');
    expect(credentialOf('Bearer', 'bearer'), '');
    expect(credentialOf('Bearer\ta b', 'bearer'), 'a b');
  });

  test('gives null for another scheme', () {
    expect(credentialOf('BearerX a', 'bearer'), isNull);
    expect(credentialOf('Basic a', 'bearer'), isNull);
    expect(credentialOf('Bear', 'bearer'), isNull);
    expect(credentialOf('', 'basic'), isNull);
  });

  test('a value with many inner spaces takes linear time', () {
    final value = 'Bearer a${' ' * 16000}b';
    final watch = Stopwatch()..start();
    for (var i = 0; i < 10; i++) {
      expect(credentialOf(value, 'bearer'), startsWith('a'));
      expect(credentialOf(value.replaceFirst('Bearer', 'Basic'), 'basic'), endsWith('b'));
    }
    expect(watch.elapsedMilliseconds, lessThan(200));
  });
}
