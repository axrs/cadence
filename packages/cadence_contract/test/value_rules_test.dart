import 'dart:typed_data';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/rule_matchers.dart';

const fromText = ParseContext(coercion: .fromText);
const store = ParseContext(coercion: .store);

List<String> codes(Checked<Object?> result) => [for (final issue in result.issuesOrNull!) issue.code];

String pointerOf(Checked<Object?> result) =>
    result.issuesOrNull!.prefixed(const FieldKey('field')).under(.body).single.pointer!;

void main() {
  group('Date', () {
    test('parses the RFC 3339 form and prints it again', () {
      expect(Date.parse('2024-02-29').valueOrNull, const Date(2024, 2, 29));
      expect(const Date(7, 1, 2).toString(), '0007-01-02');
    });

    test('a date that is not in the calendar is an InvalidFormat', () {
      for (final text in ['2026-02-29', '2026-13-01', '2026-00-10', '2026-04-31', '2026-1-01', '20260101', '']) {
        expect(Date.parse(text).issuesOrNull!.single.kind, sameKind(const InvalidFormat(.date)), reason: text);
      }
    });

    test('compares by the calendar', () {
      final dates = [const Date(2026, 12, 7), const Date(2025, 12, 31), const Date(2026, 1, 9)]..sort();
      expect(dates.map((d) => '$d'), ['2025-12-31', '2026-01-09', '2026-12-07']);
      expect(Date.of(DateTime(2026, 12, 7, 23, 59)), const Date(2026, 12, 7));
      expect(const Date(2026, 12, 7).toDateTime(), DateTime.utc(2026, 12, 7));
    });
  });

  group('Flag', () {
    test('gives a bool', () {
      expect(const Flag().parse(true).valueOrNull, isTrue);
    });

    test('reads true and false only under fromText', () {
      expect(const Flag().parse('false', context: fromText).valueOrNull, isFalse);
      expect(codes(const Flag().parse('true')), ['cadence.type_mismatch']);
      for (final text in ['1', 'yes', 'TRUE', '']) {
        expect(codes(const Flag().parse(text, context: fromText)), ['cadence.type_mismatch'], reason: text);
      }
    });

    test('an issue has the expected type and the pointer of the field', () {
      expect(const Flag().parse(1).issuesOrNull!.single.params, {'expected': 'boolean', 'received': 'integer'});
      expect(pointerOf(const Flag().parse(null)), '/body/field');
    });
  });

  group('Timestamp', () {
    test('reads an RFC 3339 text and gives UTC', () {
      expect(const Timestamp().parse('2026-12-07T09:30:00Z').valueOrNull, DateTime.utc(2026, 12, 7, 9, 30));
      expect(
        const Timestamp().parse('2026-12-07t19:30:00.5+10:00').valueOrNull,
        DateTime.utc(2026, 12, 7, 9, 30, 0, 500),
      );
      expect(
        const Timestamp().parse('2026-12-07T09:30:00.123456789-01:30').valueOrNull,
        DateTime.utc(2026, 12, 7, 11, 0, 0, 123, 456),
      );
    });

    test('a leap second becomes the last microsecond of the second 59', () {
      expect(
        const Timestamp().parse('2016-12-31T23:59:60Z').valueOrNull,
        DateTime.utc(2016, 12, 31, 23, 59, 59, 999, 999),
      );
      expect(
        const Timestamp().parse('2017-01-01T10:59:60+11:00').valueOrNull,
        DateTime.utc(2016, 12, 31, 23, 59, 59, 999, 999),
      );
    });

    test('accepts a DataTimestamp, and a DateTime only under store', () {
      final at = DateTime.utc(2026);
      expect(const Timestamp().parse(DataTimestamp(at)).valueOrNull, at);
      expect(const Timestamp().parse(at, context: store).valueOrNull, at);
      expect(const Timestamp().parse(at).issuesOrNull!.single.code, 'cadence.type_mismatch');
    });

    test('a text without a zone or outside the calendar is an InvalidFormat', () {
      for (final text in [
        '2026-12-07T09:30:00',
        '2026-12-07',
        '2026-02-30T00:00:00Z',
        '2026-12-07T24:00:00Z',
        '2026-12-07T09:60:00Z',
        '2026-12-07T09:30:60Z',
        '2026-12-07T09:30:00+24:00',
        '2026-12-07 09:30:00Z',
      ]) {
        final issue = const Timestamp().parse(text).issuesOrNull!.single;
        expect(issue.kind, sameKind(const InvalidFormat(.timestamp)), reason: text);
        expect(issue.received, recorded(text));
      }
    });

    test('a number is a TypeMismatch', () {
      expect(const Timestamp().parse(1765099800).issuesOrNull!.single.params, {
        'expected': 'string',
        'received': 'integer',
      });
    });
  });

  group('DateOnly', () {
    test('reads a date text under every coercion', () {
      expect(const DateOnly().parse('2026-12-07').valueOrNull, const Date(2026, 12, 7));
      expect(const DateOnly().parse('2026-12-07', context: fromText).valueOrNull, const Date(2026, 12, 7));
    });

    test('accepts a Date or a DateTime only under store', () {
      expect(const DateOnly().parse(const Date(2026, 1, 1), context: store).valueOrNull, const Date(2026, 1, 1));
      expect(const DateOnly().parse(DateTime(2026, 1, 1, 22), context: store).valueOrNull, const Date(2026, 1, 1));
      expect(codes(const DateOnly().parse(const Date(2026, 1, 1))), ['cadence.type_mismatch']);
    });

    test('a bad date is an InvalidFormat at the pointer of the field', () {
      expect(codes(const DateOnly().parse('2026-02-30')), ['cadence.invalid_format']);
      expect(pointerOf(const DateOnly().parse('07/12/2026')), '/body/field');
    });
  });

  group('Bytes', () {
    test('reads base64url with or without the padding', () {
      expect(const Bytes().parse('AQID').valueOrNull, [1, 2, 3]);
      expect(const Bytes().parse('-_8').valueOrNull, [251, 255]);
      expect(const Bytes().parse('-_8=').valueOrNull, [251, 255]);
      expect(const Bytes().parse('').valueOrNull, isEmpty);
    });

    test('accepts DataBytes, and a list of ints only under store', () {
      expect(const Bytes().parse(DataBytes([9])).valueOrNull, [9]);
      expect(const Bytes().parse([1, 2], context: store).valueOrNull, [1, 2]);
      expect(codes(const Bytes().parse([1, 2])), ['cadence.type_mismatch']);
    });

    test('the result cannot be changed', () {
      final bytes = const Bytes().parse('AQID').valueOrNull!;
      expect(() => bytes[0] = 7, throwsUnsupportedError);
      expect(bytes, isA<Uint8List>());
    });

    test('a text that is not base64url is an InvalidFormat', () {
      for (final text in ['AQ+D', 'AQ/D', 'A', 'AQ=D', 'AQI==', 'AQ I']) {
        expect(
          const Bytes().parse(text).issuesOrNull!.single.kind,
          sameKind(const InvalidFormat(.base64url)),
          reason: text,
        );
      }
    });

    test('a length out of the range is TooSmall or TooLarge in bytes', () {
      expect(const Bytes(minLength: 4).parse('AQID').issuesOrNull!.single.params, {
        'measure': 'bytes',
        'limit': 4,
        'inclusive': true,
      });
      expect(codes(const Bytes(maxLength: 2).parse('AQID')), ['cadence.too_large']);
    });
  });

  group('Uuid', () {
    test('gives the UUID in lower case', () {
      expect(
        const Uuid().parse('0B6E3C1A-4F1E-4C4B-9D6E-2F1A3B4C5D6E').valueOrNull,
        '0b6e3c1a-4f1e-4c4b-9d6e-2f1a3b4c5d6e',
      );
    });

    test('a text with another form is an InvalidFormat', () {
      for (final text in ['0b6e3c1a4f1e4c4b9d6e2f1a3b4c5d6e', '{0b6e3c1a-4f1e-4c4b-9d6e-2f1a3b4c5d6e}', 'x', '']) {
        expect(codes(const Uuid().parse(text)), ['cadence.invalid_format'], reason: text);
      }
      expect(const Uuid().parse('x').issuesOrNull!.single.params, {'format': 'uuid'});
    });
  });

  group('Email', () {
    test('gives the address as it is', () {
      expect(const Email().parse('Ada.Lovelace+shop@Example.co.uk').valueOrNull, 'Ada.Lovelace+shop@Example.co.uk');
    });

    test('a text that is not an address is an InvalidFormat', () {
      for (final text in ['ada', 'ada@example', '@example.com', 'ada@@example.com', 'ada @example.com', 'ada@.com']) {
        expect(codes(const Email().parse(text)), ['cadence.invalid_format'], reason: text);
      }
      expect(codes(const Email().parse('${'a' * 250}@b.cd')), ['cadence.invalid_format']);
      for (final text in ['a\u0000b@x.com', 'a\u0007@x.com', 'a@x\u007f.com', 'a@x.c\u001fom']) {
        expect(codes(const Email().parse(text)), ['cadence.invalid_format'], reason: text);
      }
      expect(codes(const Email().parse(7)), ['cadence.type_mismatch']);
    });
  });

  test('every rule describes its format', () {
    expect(
      <Schema<Object>>[
        const Flag(),
        const Timestamp(),
        const DateOnly(),
        const Bytes(maxLength: 8),
        const Uuid(),
        const Email(),
      ].map((r) => Data.debug(r.describe().toData())),
      [
        '{"type": "boolean"}',
        '{"constraints": {"format": "timestamp"}, "type": "string"}',
        '{"constraints": {"format": "date"}, "type": "string"}',
        '{"constraints": {"maxLength": 8}, "type": "bytes"}',
        '{"constraints": {"format": "uuid"}, "type": "string"}',
        '{"constraints": {"format": "email"}, "type": "string"}',
      ],
    );
  });

  test('the rules can be const', () {
    const rules = [Flag(), Timestamp(), DateOnly(), Bytes(), Uuid(), Email()];
    expect(rules, hasLength(6));
  });
}
