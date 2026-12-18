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
    test('parses the RFC 3339 form', () {
      expect(Date.parse('2024-02-29').valueOrNull, const Date(2024, 2, 29));
    });

    test('prints the RFC 3339 form with four digits for the year', () {
      expect(const Date(7, 1, 2).toString(), '0007-01-02');
    });

    for (final text in ['2026-02-29', '2026-13-01', '2026-00-10', '2026-04-31', '2026-1-01', '20260101', '']) {
      test('"$text" is not in the calendar, so it is an InvalidFormat', () {
        expect(Date.parse(text).issuesOrNull!.single.kind, sameKind(const InvalidFormat(.date)));
      });
    }

    test('compares by the calendar', () {
      final dates = [const Date(2026, 12, 7), const Date(2025, 12, 31), const Date(2026, 1, 9)]..sort();
      expect(dates.map((d) => '$d'), ['2025-12-31', '2026-01-09', '2026-12-07']);
    });

    test('of gives the local date of a DateTime', () {
      expect(Date.of(DateTime(2026, 12, 7, 23, 59)), const Date(2026, 12, 7));
    });

    test('toDateTime gives midnight in UTC', () {
      expect(const Date(2026, 12, 7).toDateTime(), DateTime.utc(2026, 12, 7));
    });
  });

  group('Flag', () {
    test('gives a bool', () {
      expect(const Flag().parse(true).valueOrNull, isTrue);
    });

    test('reads the text false under fromText', () {
      expect(const Flag().parse('false', context: fromText).valueOrNull, isFalse);
    });

    test('a text is a TypeMismatch without fromText', () {
      expect(codes(const Flag().parse('true')), ['cadence.type_mismatch']);
    });

    for (final text in ['1', 'yes', 'TRUE', '']) {
      test('"$text" is a TypeMismatch also under fromText', () {
        expect(codes(const Flag().parse(text, context: fromText)), ['cadence.type_mismatch']);
      });
    }

    test('an issue has the expected type and the received type', () {
      expect(const Flag().parse(1).issuesOrNull!.single.params, {'expected': 'boolean', 'received': 'integer'});
    });

    test('an issue has the pointer of the field', () {
      expect(pointerOf(const Flag().parse(null)), '/body/field');
    });
  });

  group('Timestamp', () {
    for (final (text, utc) in [
      ('2026-12-07T09:30:00Z', DateTime.utc(2026, 12, 7, 9, 30)),
      ('2026-12-07t19:30:00.5+10:00', DateTime.utc(2026, 12, 7, 9, 30, 0, 500)),
      ('2026-12-07T09:30:00.123456789-01:30', DateTime.utc(2026, 12, 7, 11, 0, 0, 123, 456)),
    ]) {
      test('reads the RFC 3339 text $text as UTC', () {
        expect(const Timestamp().parse(text).valueOrNull, utc);
      });
    }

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

    for (final (name, data) in [
      ('a text whose offset moves it after 9999', '9999-12-31T23:59:59-01:00'),
      ('a text whose offset moves it before 0000', '0000-01-01T00:00:00+01:00'),
      ('a DataTimestamp of the year 10000', DataTimestamp(DateTime.utc(10000))),
      ('a DateTime of the year -1', DateTime.utc(-1)),
    ]) {
      test('refuses $name', () {
        expect(codes(const Timestamp().parse(data, context: store)), ['cadence.invalid_format']);
      });
    }

    for (final text in ['0000-01-01T00:00:00.000Z', '9999-12-31T23:59:59.999999Z']) {
      test('reads $text, and reads the text of the result again', () {
        final value = const Timestamp().parse(text).valueOrNull!;
        expect(const Timestamp().parse(value.toIso8601String()).valueOrNull, value);
      });
    }

    test('accepts a DataTimestamp', () {
      final at = DateTime.utc(2026);
      expect(const Timestamp().parse(DataTimestamp(at)).valueOrNull, at);
    });

    test('accepts a DateTime under store', () {
      final at = DateTime.utc(2026);
      expect(const Timestamp().parse(at, context: store).valueOrNull, at);
    });

    test('a DateTime is a TypeMismatch without store', () {
      expect(const Timestamp().parse(DateTime.utc(2026)).issuesOrNull!.single.code, 'cadence.type_mismatch');
    });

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
      test('"$text" has no zone or is outside the calendar, so it is an InvalidFormat', () {
        final issue = const Timestamp().parse(text).issuesOrNull!.single;
        expect(issue.kind, sameKind(const InvalidFormat(.timestamp)));
        expect(issue.received, recorded(text));
      });
    }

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
    for (final (text, bytes) in [
      ('AQID', [1, 2, 3]),
      ('-_8', [251, 255]),
      ('-_8=', [251, 255]),
      ('', <int>[]),
    ]) {
      test('reads the base64url "$text", with or without the padding', () {
        expect(const Bytes().parse(text).valueOrNull, bytes);
      });
    }

    test('accepts DataBytes', () {
      expect(const Bytes().parse(DataBytes([9])).valueOrNull, [9]);
    });

    test('accepts a list of ints under store', () {
      expect(const Bytes().parse([1, 2], context: store).valueOrNull, [1, 2]);
    });

    test('a list of ints is a TypeMismatch without store', () {
      expect(codes(const Bytes().parse([1, 2])), ['cadence.type_mismatch']);
    });

    test('the result cannot be changed', () {
      final bytes = const Bytes().parse('AQID').valueOrNull!;
      expect(() => bytes[0] = 7, throwsUnsupportedError);
      expect(bytes, isA<Uint8List>());
    });

    for (final text in ['AQ+D', 'AQ/D', 'A', 'AQ=D', 'AQI==', 'AQ I']) {
      test('"$text" is not base64url, so it is an InvalidFormat', () {
        expect(const Bytes().parse(text).issuesOrNull!.single.kind, sameKind(const InvalidFormat(.base64url)));
      });
    }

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

    for (final text in ['0b6e3c1a4f1e4c4b9d6e2f1a3b4c5d6e', '{0b6e3c1a-4f1e-4c4b-9d6e-2f1a3b4c5d6e}', 'x', '']) {
      test('"$text" has another form, so it is an InvalidFormat', () {
        expect(codes(const Uuid().parse(text)), ['cadence.invalid_format']);
      });
    }

    test('the issue names the format uuid', () {
      expect(const Uuid().parse('x').issuesOrNull!.single.params, {'format': 'uuid'});
    });
  });

  group('Email', () {
    test('gives the address as it is', () {
      expect(const Email().parse('Ada.Lovelace+shop@Example.co.uk').valueOrNull, 'Ada.Lovelace+shop@Example.co.uk');
    });

    for (final (name, text) in [
      ('no @', 'ada'),
      ('no dot in the domain', 'ada@example'),
      ('no local part', '@example.com'),
      ('two @', 'ada@@example.com'),
      ('a space', 'ada @example.com'),
      ('an empty label', 'ada@.com'),
      ('more than 254 characters', '${'a' * 250}@b.cd'),
      ('a NUL', 'a\u0000b@x.com'),
      ('a BEL', 'a\u0007@x.com'),
      ('a DEL', 'a@x\u007f.com'),
      ('a unit separator', 'a@x.c\u001fom'),
    ]) {
      test('a text with $name is not an address, so it is an InvalidFormat', () {
        expect(codes(const Email().parse(text)), ['cadence.invalid_format']);
      });
    }

    test('a number is a TypeMismatch', () {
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
