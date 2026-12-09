import 'package:cadence_auth/src/credential_scheme.dart';
import 'package:test/test.dart';

void main() {
  test('gives the credential after the scheme, and ignores the case of the scheme', () {
    expect(credentialOf('bearer', 'Bearer a.b.c'), 'a.b.c');
    expect(credentialOf('basic', '  BASIC   dXNlcg==  '), 'dXNlcg==');
    expect(credentialOf('bearer', 'Bearer'), '');
    expect(credentialOf('bearer', 'Bearer\ta b'), 'a b');
  });

  test('gives null for another scheme', () {
    expect(credentialOf('bearer', 'BearerX a'), isNull);
    expect(credentialOf('bearer', 'Basic a'), isNull);
    expect(credentialOf('bearer', 'Bear'), isNull);
    expect(credentialOf('basic', ''), isNull);
  });

  test('a value with many inner spaces takes linear time', () {
    final value = 'Bearer a${' ' * 16000}b';
    final watch = Stopwatch()..start();
    final bearers = List.generate(10, (_) => credentialOf('bearer', value));
    final basics = List.generate(10, (_) => credentialOf('basic', value.replaceFirst('Bearer', 'Basic')));
    expect(bearers, everyElement(startsWith('a')));
    expect(basics, everyElement(endsWith('b')));
    expect(watch.elapsedMilliseconds, lessThan(200));
  });
}
