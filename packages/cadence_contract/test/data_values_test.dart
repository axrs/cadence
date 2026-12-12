import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

void main() {
  group('DataTimestamp', () {
    test('keeps the time in UTC', () {
      final local = DateTime(2026, 1, 31, 9, 30);
      expect(DataTimestamp(local).value.isUtc, isTrue);
      expect(DataTimestamp(local).value.isAtSameMomentAs(local), isTrue);
    });

    test('is equal to the same point in time in a different zone', () {
      final utc = DateTime.utc(2026, 1, 31, 9, 30);
      expect(DataTimestamp(utc), DataTimestamp(utc.toLocal()));
      expect(DataTimestamp(utc).hashCode, DataTimestamp(utc.toLocal()).hashCode);
      expect(DataTimestamp(utc), isNot(DataTimestamp(utc.add(const Duration(milliseconds: 1)))));
    });

    test('shows the RFC 3339 text in UTC', () {
      expect(DataTimestamp(DateTime.utc(2026, 1, 31, 9, 30)).toString(), 'timestamp(2026-01-31T09:30:00.000Z)');
    });
  });

  group('DataBytes', () {
    test('keeps a copy that cannot be changed', () {
      final source = [1, 2, 3];
      final bytes = DataBytes(source);
      source[0] = 9;
      expect(bytes.bytes, [1, 2, 3]);
      expect(() => bytes.bytes[0] = 9, throwsUnsupportedError);
    });

    test('is equal by content', () {
      expect(DataBytes([1, 2, 3]), DataBytes([1, 2, 3]));
      expect(DataBytes([1, 2, 3]).hashCode, DataBytes([1, 2, 3]).hashCode);
      expect(DataBytes([1, 2, 3]), isNot(DataBytes([1, 2])));
    });

    test('shows the bytes in base64url', () {
      expect(DataBytes([251, 255]).toString(), 'bytes(-_8=)');
    });
  });

  group('DataDecimal', () {
    test('parse reads the digits and the scale', () {
      final decimal = DataDecimal.parse('19.95').valueOrNull!;
      expect(decimal.unscaled, BigInt.from(1995));
      expect(decimal.scale, 2);
      expect(decimal.text, '19.95');
    });

    test('parse refuses a text of more than maxTextLength characters, fast', () {
      final watch = Stopwatch()..start();
      final long = DataDecimal.parse('0.${'1' * 1000000}');
      expect(long.issuesOrNull!.single.kind, isA<TooLarge>());
      // A parse of all the digits takes many seconds. The limit is high, so that the load of `task check` does not fail it.
      expect(watch.elapsedMilliseconds, lessThan(1000));
      expect(DataDecimal.parse('1' * DataDecimal.maxTextLength), isA<Pass<DataDecimal>>());
    });

    for (final text in ['0', '-0.5', '0.05', '19.90', '-123', '123456789012345678901234567890.123']) {
      test('the text of the parse of $text is the same text', () {
        expect(DataDecimal.parse(text).valueOrNull!.text, text);
      });
    }

    test('the text of the parse of +1.5 has no sign', () {
      expect(DataDecimal.parse('+1.5').valueOrNull!.text, '1.5');
    });

    for (final text in ['', '1.', '.5', '1e3', 'abc', '1.2.3', ' 1']) {
      test('parse gives InvalidFormat for "$text", which is not a decimal', () {
        final issue = DataDecimal.parse(text).issuesOrNull!.single;
        expect((issue.code, (issue.received as Recorded).value), ('cadence.invalid_format', text));
        expect(issue.params, {'format': 'decimal'});
      });
    }

    test('the scale is a part of the value', () {
      expect(DataDecimal.parse('19.9').valueOrNull, DataDecimal(BigInt.from(199), 1));
      expect(DataDecimal.parse('19.90').valueOrNull, isNot(DataDecimal.parse('19.9').valueOrNull));
    });

    test('a negative scale gives the same value with the scale 0', () {
      expect(DataDecimal(BigInt.from(12), -2).text, '1200');
    });
  });

  group('DataFile', () {
    test('a file with bytes knows its length', () {
      final file = DataFile.bytes([1, 2, 3], filename: 'a.png', declaredType: 'image/png');
      expect(file.length, 3);
      expect(file.stream, isNull);
      expect(file.toString(), 'file("a.png", image/png, 3 bytes)');
    });

    test('files with the same name, type and bytes are equal', () {
      final a = DataFile.bytes([1, 2], filename: 'a.txt');
      expect(a, DataFile.bytes([1, 2], filename: 'a.txt'));
      expect(a.hashCode, DataFile.bytes([1, 2], filename: 'a.txt').hashCode);
      expect(a, isNot(DataFile.bytes([1, 2], filename: 'b.txt')));
    });

    test('a file with a stream is equal only to itself', () {
      final a = DataFile.stream(Stream.value([1]), length: 1);
      final b = DataFile.stream(Stream.value([1]), length: 1);
      expect(a, a);
      expect(a, isNot(b));
      expect(a.bytes, isNull);
      expect(a.toString(), 'file(no name, no type, 1 bytes, stream)');
    });
  });

  group('in the Data helpers', () {
    final value = <String, Object?>{
      'at': DataTimestamp(DateTime.utc(2026)),
      'raw': DataBytes([1]),
      'price': DataDecimal.parse('9.50').valueOrNull,
      'file': DataFile.bytes([1], filename: 'a'),
    };

    test('are Data', () {
      expect(Data.isData(value), isTrue);
    });

    test('compare by value', () {
      final same = <String, Object?>{
        'file': DataFile.bytes([1], filename: 'a'),
        'price': DataDecimal(BigInt.from(950), 2),
        'raw': DataBytes([1]),
        'at': DataTimestamp(DateTime.utc(2026).toLocal()),
      };
      expect(Data.equals(value, same), isTrue);
      expect(Data.hash(value), Data.hash(same));
    });

    test('are not equal to a text with the same content', () {
      expect(Data.equals(DataDecimal.parse('1.5').valueOrNull, '1.5'), isFalse);
      expect(Data.equals(DataTimestamp(DateTime.utc(2026)), '2026-01-01T00:00:00.000Z'), isFalse);
    });

    test('have a stable debug form', () {
      expect(
        Data.debug(value),
        '{"at": timestamp(2026-01-01T00:00:00.000Z), "file": file("a", no type, 1 bytes), '
        '"price": decimal(9.50), "raw": bytes(AQ==)}',
      );
    });
  });
}
