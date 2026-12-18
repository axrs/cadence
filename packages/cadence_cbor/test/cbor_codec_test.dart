import 'dart:typed_data';

import 'package:cadence/cadence.dart' show MediaType;
import 'package:cadence_cbor/cadence_cbor.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

const codec = CborCodec();

Uint8List hex(String text) => Uint8List.fromList([
  for (var i = 0; i < text.length; i += 2) int.parse(text.substring(i, i + 2), radix: 16),
]);

String encodeHex(Object? data) =>
    codec.encode(data).valueOrNull!.bytes!.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

Object? decodeHex(String text) => codec.decode(hex(text)).valueOrNull;

void main() {
  runCodecConformance(
    'CborCodec',
    CodecUnderTest(
      codec,
      limitedTo: (n) => CborCodec(maxNodes: n),
      keysLimitedTo: (n) => CborCodec(maxKeysPerObject: n),
    ),
  );
  runCodecConformance(
    'CborCodec with the problem type application/cbor',
    CodecUnderTest(
      const CborCodec(problemType: MediaType('application', 'cbor')),
      limitedTo: (n) => CborCodec(problemType: const MediaType('application', 'cbor'), maxNodes: n),
    ),
  );

  test('the media types are application/cbor and application/problem+cbor', () {
    expect('${codec.mediaType}', 'application/cbor');
    expect('${codec.problemType}', 'application/problem+cbor');
    expect(codec.accepts.map((type) => '$type'), containsAll(['application/cbor', 'application/*+cbor']));
    expect((codec.canDecode, codec.canEncode, codec.textOnly), (true, true, false));
    expect(codec.encode(1).valueOrNull!.contentType, 'application/cbor');
  });

  group('encode gives the bytes of RFC 8949 appendix A', () {
    for (final (data, bytes) in <(Object?, String)>[
      (0, '00'),
      (23, '17'),
      (24, '1818'),
      (1000000, '1a000f4240'),
      (-1, '20'),
      (-1000, '3903e7'),
      (BigInt.parse('18446744073709551615'), '1bffffffffffffffff'),
      (BigInt.parse('18446744073709551616'), 'c249010000000000000000'),
      (BigInt.parse('-18446744073709551617'), 'c349010000000000000000'),
      (1.1, 'fb3ff199999999999a'),
      (false, 'f4'),
      (true, 'f5'),
      (null, 'f6'),
      ('', '60'),
      ('ü', '62c3bc'),
      (DataBytes([1, 2, 3, 4]), '4401020304'),
      (DataDecimal(BigInt.from(27315), 2), 'c48221196ab3'),
      (
        [
          1,
          [2, 3],
        ],
        '8201820203',
      ),
      (
        {'a': 1},
        'a16161'
            '01',
      ),
    ]) {
      test('$data', () => expect(encodeHex(data), bytes));
    }

    test('a timestamp is tag 0 with an RFC 3339 text in UTC', () {
      final time = DataTimestamp(DateTime.utc(2013, 3, 21, 20, 4));
      expect(encodeHex(time), startsWith('c078'));
      expect(decodeHex(encodeHex(time)), time);
    });
  });

  group('decode reads RFC 8949 appendix A', () {
    for (final (bytes, data) in <(String, Object?)>[
      ('1bffffffffffffffff', BigInt.parse('18446744073709551615')),
      ('3bffffffffffffffff', BigInt.parse('-18446744073709551616')),
      ('c249010000000000000000', BigInt.parse('18446744073709551616')),
      ('c24101', 1),
      ('f93c00', 1.0),
      ('f9c400', -4.0),
      ('f90001', 5.960464477539063e-8),
      ('f97c00', double.infinity),
      ('fa47c35000', 100000.0),
      ('f7', null),
      ('c11a514b67b0', DataTimestamp(DateTime.utc(2013, 3, 21, 20, 4))),
      ('c1fb41d452d9ec200000', DataTimestamp(DateTime.utc(2013, 3, 21, 20, 4, 0, 500))),
      ('c074323031332d30332d32315432303a30343a30305a', DataTimestamp(DateTime.utc(2013, 3, 21, 20, 4))),
      ('d82076687474703a2f2f7777772e6578616d706c652e636f6d', 'http://www.example.com'),
      ('5f42010243030405ff', DataBytes([1, 2, 3, 4, 5])),
      ('7f657374726561646d696e67ff', 'streaming'),
      ('9fff', <Object?>[]),
      (
        '9f018202039f0405ffff',
        [
          1,
          [2, 3],
          [4, 5],
        ],
      ),
      (
        'bf61610161629f0203ffff',
        {
          'a': 1,
          'b': [2, 3],
        },
      ),
    ]) {
      test(bytes, () => expect(Data.equals(decodeHex(bytes), data), isTrue, reason: '${decodeHex(bytes)}'));
    }
  });

  test('each Data value comes back the same after encode and decode', () {
    final data = {
      'id': 'prd_1',
      'count': 3,
      'big': BigInt.parse('-123456789012345678901234567890'),
      'price': DataDecimal(BigInt.from(1990), 2),
      'ratio': 0.25,
      'image': DataBytes([0, 255, 7]),
      'updatedAt': DataTimestamp(DateTime.utc(2026, 12, 6, 1, 2, 3)),
      'tags': ['a', null, true],
      'nested': <String, Object?>{},
    };
    final back = decodeHex(encodeHex(data));
    expect(Data.equals(back, data), isTrue, reason: '$back');
    expect((back! as Map)['price'], isA<DataDecimal>().having((d) => d.text, 'text', '19.90'));
  });

  group('decode gives Malformed (400) with the offset, and does not throw', () {
    for (final (name, bytes, offset) in [
      ('no bytes', '', 0),
      ('a byte after the item', '0001', 1),
      ('a short argument', '1a0000', 3),
      ('a length longer than the body', '5affffffff', 5),
      ('a short float', 'fa4700', 1),
      ('a key that is not a text', 'a10101', 1),
      ('a key two times', 'a2616101616102', 4),
      ('a break code alone', 'ff', 0),
      ('a text that is not UTF-8', '62c328', 3),
      ('a chunk of an other type', '5f6161ff', 1),
      ('a reserved additional information', '1c', 0),
      ('tag 0 on a number', 'c001', 0),
      (
        'tag 0 with no offset, which a server reads in its own time zone',
        'c073323032362d30312d30315430303a30303a3030',
        0,
      ),
      ('tag 0 with a date only', 'c06a323032362d30312d3031', 0),
      ('tag 0 with a space as the separator', 'c074323032362d30312d30312030303a30303a30305a', 0),
      ('tag 4 with one item', 'c48101', 0),
      ('tag 4 with an exponent of 3,000,000', 'c4821a002dc6c001', 0),
      ('tag 4 with an exponent of -3,000,000', 'c4823a002dc6bf01', 0),
      ('tag 1 out of the range of a date', 'c11b7fffffffffffffff', 0),
      ('tag 1 at the start of the year 10000', 'c11b0000003afff44180', 0),
      ('tag 1 one second before the year 0000', 'c13b0000000e79747c00', 0),
      ('a bignum of 65 bytes', 'c25841${'01' * 65}', 0),
    ]) {
      test(name, () {
        final checked = codec.decode(hex(bytes));
        expect(checked, isA<Fail<Object?>>());
        final issue = (checked as Fail).issues.single;
        expect((issue.kind as Malformed).format, 'cbor');
        expect((issue.kind as Malformed).offset, offset);
      });
    }

    test('the largest bignum, exponent and time pass, fast', () {
      final watch = Stopwatch()..start();
      expect(codec.decode(hex('c25840${'ff' * 64}')).valueOrNull, BigInt.parse('ff' * 64, radix: 16));
      final decimal = codec.decode(hex('c48219${maxDecimalExponent.toRadixString(16).padLeft(4, '0')}01'));
      expect(decimal.valueOrNull, isA<DataDecimal>());
      expect(codec.decode(hex('c11b0000003afff4417f')).valueOrNull, isA<DataTimestamp>());
      expect(watch.elapsedMilliseconds, lessThan(200));
    });
  });

  test('an array of indefinite length with 1 MiB of byte strings stops at the default of maxNodes', () {
    final wide = Uint8List.fromList([0x9F, ...List.filled(1 << 20, 0x40), 0xFF]);

    expect(codec.decode(wide).issuesOrNull?.single.code, 'cadence.too_large');
  });

  test('a CBOR sequence has the items with no separator, and a problem is the map \$problem', () {
    String hexOf(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    expect('${codec.sequenceType}', 'application/cbor-seq');
    expect(hexOf(codec.encodeItem(1).valueOrNull!) + hexOf(codec.encodeItem('a').valueOrNull!), '016161');
    final problem = codec.encodeProblemItem({'status': 404}).valueOrNull!;
    expect(codec.decode(Uint8List.fromList(problem)).valueOrNull, {
      r'$problem': {'status': 404},
    });
  });

  group('maxKeysPerObject', () {
    const limited = CborCodec(maxKeysPerObject: 2);

    test('a map of indefinite length with more keys gives TooLarge', () {
      // {_ "a": 0, "b": 0, "c": 0}
      final issue = limited.decode(hex('bf616100616200616300ff')).issuesOrNull?.single;

      expect((issue?.code, issue?.params['limit']), ('cadence.too_large', 2));
    });

    test('a map with a length of more keys gives TooLarge before the keys', () {
      // A map of 3 pairs, with no pairs in the bytes.
      expect(limited.decode(hex('a3000000')).issuesOrNull?.single.code, 'cadence.too_large');
    });

    test('a map with a length longer than the bytes is Malformed', () {
      expect(limited.decode(hex('b90100')).issuesOrNull?.single.code, 'cadence.malformed');
    });
  });

  group('the 64-bit range', () {
    final maxInt = BigInt.parse('9223372036854775807');

    for (final (data, bytes) in <(Object, String)>[
      (9223372036854775807, '1b7fffffffffffffff'),
      (-9223372036854775807 - 1, '3b7fffffffffffffff'),
      (4294967296, '1b0000000100000000'),
      (-4294967297, '3b0000000100000000'),
    ]) {
      test('the int $data has the smallest head', () => expect(encodeHex(data), bytes));
    }

    test('a BigInt out of the range of an int has an argument of 8 bytes', () {
      expect(encodeHex(maxInt + .one), '1b8000000000000000');
      expect(encodeHex(-maxInt - .two), '3b8000000000000000');
      expect(encodeHex(BigInt.from(5)), '05');
    });

    test('decode gives an int in the range of an int, and a BigInt out of it', () {
      expect(decodeHex('1b7fffffffffffffff'), 9223372036854775807);
      expect(decodeHex('3b7ffffffffffffffe'), -9223372036854775807);
      expect(decodeHex('1b8000000000000000'), maxInt + .one);
      expect(decodeHex('3b7fffffffffffffff'), -maxInt - .one);
      expect(decodeHex('3b8000000000000000'), -maxInt - .two);
    });

    test('a tag number above 2^63 - 1 is an unknown tag', () {
      expect(decodeHex('dbffffffffffffffff01'), 1);
    });

    test('a length above 2^63 - 1 is Malformed', () {
      expect(codec.decode(hex('5bffffffffffffffff00')).issuesOrNull?.single.code, 'cadence.malformed');
    });
  });

  test('the pointer of a deep value that CBOR cannot write is exact', () {
    final data = List.generate(30, (level) => level).fold<Object?>(
      [1, Object()],
      (data, level) => {level.isEven ? 'a/b' : 'c~d': data},
    );
    final kind = codec.encode(data).issuesOrNull!.single.kind as Unexpected;
    final pointer = '${List.generate(15, (_) => '/c~0d/a~1b').join()}/1';

    expect((kind.error as ArgumentError).message, 'The value at "$pointer" is a Object. CBOR cannot write it.');
  });
}
