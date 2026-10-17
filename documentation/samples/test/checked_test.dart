import 'package:cadence_doc_samples/concepts/checked.dart';
import 'package:test/test.dart';

void main() {
  test('parsePort gives the port, or the issues', () {
    expect(describe(parsePort('8080')), 'port 8080');
    expect(describe(parsePort('http')), 'issues: cadence.invalid_format');
    expect(describe(parsePort('70000')), 'issues: cadence.too_large');
  });
}
