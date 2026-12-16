import 'package:cadence/src/support/json_value.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

void main() {
  test('bytes become base64url, as in a response, so the Bytes rule reads them again', () {
    final text = jsonValueOf(DataBytes(const [251, 255]));

    expect(text, '-_8=');
    expect(const Bytes().parse(text, context: const ParseContext()).valueOrNull, [251, 255]);
  });
}
