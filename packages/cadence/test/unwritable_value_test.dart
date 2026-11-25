import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

String messageOf(Checked<Object?> checked) {
  final kind = checked.issuesOrNull!.single.kind as Unexpected;
  return (kind.error as ArgumentError).message as String;
}

void main() {
  group('dataText', () {
    test('a timestamp gives an RFC 3339 text in UTC', () {
      final at = DataTimestamp(DateTime.utc(2026, 12, 13, 8, 30));

      expect(dataText(at), '2026-12-13T08:30:00.000Z');
    });

    test('bytes give a base64url text', () {
      expect(dataText(DataBytes(const [0xFB, 0xFF])), '-_8=');
    });

    test('a decimal gives its text', () {
      expect(dataText(DataDecimal(BigInt.from(1990), 2)), '19.90');
    });

    test('a value that is not a Data scalar gives null', () {
      expect([null, 'a', 1, 1.5, true, BigInt.one, const <Object?>[], Object()].map(dataText), everyElement(isNull));
    });
  });

  group('ValuePath', () {
    test('a ValuePath gives the JSON pointer of its segments', () {
      final path = ValuePath();
      expect(path.pointer, '');
      path
        ..enter('a/b')
        ..enter(2)
        ..enter('c~d');
      expect(path.pointer, '/a~1b/2/c~0d');
      path.leave();
      expect(path.pointer, '/a~1b/2');
    });
  });

  group('UnwritableValue', () {
    test('a number that is not finite gives its pointer and the format', () {
      final error = UnwritableValue(double.nan, at: '/a/1', format: 'JSON');

      expect(error.message, 'The number at "/a/1" is not finite. JSON cannot write it.');
    });

    test('a value of another type gives its pointer and its type, but not the value', () {
      final error = UnwritableValue(Uri.parse('https://secret.example'), at: '/a~1b', format: 'XML');

      expect(error.message, startsWith('The value at "/a~1b" is a '));
      expect(error.message, endsWith('. XML cannot write it.'));
      expect(error.message, isNot(contains('secret')));
    });

    test('guard gives the result of the write', () {
      expect(UnwritableValue.guard(() => 42).valueOrNull, 42);
    });

    test('guard gives an internal issue with the message of an UnwritableValue', () {
      final checked = UnwritableValue.guard(() => throw UnwritableValue(Object(), at: '/0', format: 'CBOR'));

      expect(checked.issuesOrNull!.single.status, 500);
      expect(messageOf(checked), 'The value at "/0" is a Object. CBOR cannot write it.');
    });

    test('guard gives an internal issue with each other error, and does not throw', () {
      final error = StateError('broken');

      final checked = UnwritableValue.guard<int>(() => throw error);

      expect((checked.issuesOrNull!.single.kind as Unexpected).error, same(error));
    });
  });

  group('the shared values of the codecs', () {
    test('each codec of cadence has the same limits of a decode', () {
      expect((Codec.defaultMaxNodes, Codec.maxDepth), (100000, 512));
      expect((JsonCodec.defaultMaxNodes, JsonCodec.maxDepth), (Codec.defaultMaxNodes, Codec.maxDepth));
    });

    test('the problem item of a stream has the key \$problem', () {
      expect(SequenceCodec.problemKey, r'$problem');
    });
  });
}
