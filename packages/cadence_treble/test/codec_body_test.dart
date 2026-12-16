import 'package:cadence/cadence.dart' as cadence;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:test/test.dart';
import 'package:treble/mock.dart';
import 'package:treble/treble.dart' as treble;
import 'package:treble/wires.dart' show VerboseWire;

void main() {
  test('toString shows the media type and the Data, and hides the secret fields at each depth', () {
    final body = CodecBody({
      'email': 'a@shop.test',
      'password': 'hunter2',
      'device': {
        'name': 'phone',
        'accessToken': 'abc',
        'keys': [
          {'API-Key': 'k1', 'label': 'main'},
        ],
      },
      'avatar': DataFile.bytes([1, 2, 3], filename: 'me.png', declaredType: 'image/png'),
    }, const cadence.JsonCodec());

    final text = '$body';
    expect(
      text,
      '<application/json> {email: a@shop.test, password: <hidden>, '
      'device: {name: phone, accessToken: <hidden>, keys: [{API-Key: <hidden>, label: main}]}, '
      'avatar: file("me.png", image/png, 3 bytes)}',
    );
    expect(text, isNot(anyOf(contains('hunter2'), contains('abc'), contains('k1'))));
  });

  test('VerboseWire logs a cadence body with its secrets hidden', () async {
    final lines = <String>[];
    final wire = MkWire()..next(MkAnswer(status: 204));
    final api = treble.Api(
      base: Uri.parse('https://shop.test'),
      wire: VerboseWire(wire, log: (line) => lines.add('$line')),
    );
    await api
        .request(
          '/sessions',
          method: treble.HttpMethod.post,
          body: const CodecBody({'email': 'a@shop.test', 'password': 'hunter2'}, cadence.JsonCodec()),
        )
        .fetch();
    final log = lines.join('\n');
    expect(log, contains('<application/json> {email: a@shop.test, password: <hidden>}'));
    expect(log, isNot(contains('hunter2')));
  });
}
