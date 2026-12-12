import 'dart:convert' hide JsonCodec;
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

const codec = JsonCodec();

String encoded(Object? data) => utf8.decode(codec.encode(data).valueOrNull!.bytes!);

Uint8List bytesOf(String text) => utf8.encode(text);

/// Gives a value with an `Object` at the depth of 30 maps, under keys that need escapes in a pointer.
Object? deepObject() {
  Object? data = [1, Object()];
  for (var level = 0; level < 30; level++) {
    data = {level.isEven ? 'a/b' : 'c~d': data};
  }
  return data;
}

void main() {
  runCodecConformance(
    'JsonCodec',
    CodecUnderTest(
      codec,
      limitedTo: (n) => JsonCodec(maxNodes: n),
      keysLimitedTo: (n) => JsonCodec(maxKeysPerObject: n),
    ),
  );

  group('MediaType', () {
    test('parse gives the type, the subtype and the parameters', () {
      final type = MediaType.tryParse('Application/JSON; Charset="UTF-8" ; q')!;
      expect((type.type, type.subtype, type.essence), ('application', 'json', 'application/json'));
      expect(type.parameters, {'charset': 'UTF-8'});
      expect(type.toString(), 'application/json; charset=UTF-8');
    });

    for (final text in ['', 'json', 'a/b/c', 'a /b', '/json', 'text/']) {
      test('"$text" is not a media type, so it gives null', () {
        expect(MediaType.tryParse(text), isNull);
      });
    }

    test('equality uses the essence and the parameters', () {
      expect(MediaType.tryParse('application/json'), MediaType.json);
      expect(MediaType.tryParse('application/json').hashCode, MediaType.json.hashCode);
      expect(MediaType.tryParse('application/json; charset=utf-8'), isNot(MediaType.json));
      expect(MediaType.problemJson.suffix, 'json');
      expect(MediaType.json.suffix, isNull);
    });
  });

  group('JsonCodec encode', () {
    test('plain JSON values give the same bytes as jsonEncode', () {
      final data = {
        'a': 1,
        'b': [true, null, 1.5, 'x'],
        'c': {'d': 'é ✓'},
        'e': 'quote " and backslash \\ and tab \t',
      };
      expect(codec.encode(data).valueOrNull!.bytes, utf8.encode(jsonEncode(data)));
    });

    test('the body has the media type application/json, and the codec fixes it', () {
      final body = codec.encode(const {'a': 1}).valueOrNull!;
      expect(body.contentType, 'application/json');
      expect(body.fixesMediaType, isTrue);
      expect(body.contentTypeFor('text/plain'), 'application/json');
    });

    test('a timestamp is an RFC 3339 text in UTC', () {
      final local = DateTime.utc(2026, 12, 7, 9, 30).toLocal();
      expect(encoded(DataTimestamp(local)), '"2026-12-07T09:30:00.000Z"');
    });

    test('bytes are a base64url text', () {
      expect(encoded(DataBytes(const [251, 255, 191])), '"-_-_"');
    });

    test('a decimal is its text, with its scale', () {
      expect(encoded(DataDecimal(BigInt.from(1990), 2)), '"19.90"');
    });

    test('a BigInt is a number in the safe range, and a text outside it', () {
      final safe = BigInt.from(9007199254740991);
      expect(encoded([safe, -safe]), '[9007199254740991,-9007199254740991]');
      expect(encoded([safe + .one, -safe - .one]), '["9007199254740992","-9007199254740992"]');
    });

    test('a value that is not finite is an internal issue with its location', () {
      final issue = codec
          .encode({
            'a': [1, double.nan],
          })
          .issuesOrNull!
          .single;
      expect(issue.status, 500);
      expect(((issue.kind as Unexpected).error as ArgumentError).message, contains('"/a/1"'));
    });

    test('a value that is not Data is an internal issue, and the message does not show the value', () {
      final issue = codec.encode({'a/b': Object()}).issuesOrNull!.single;
      final message = ((issue.kind as Unexpected).error as ArgumentError).message as String;
      expect(message, contains('"/a~1b"'));
      expect(message, contains('Object'));
    });

    test('a file is request Data only, so JSON cannot write it', () {
      final file = DataFile.bytes(const [1], filename: 'a.txt');
      expect(codec.encode([file]).issuesOrNull!.single.code, 'cadence.unexpected');
    });

    test('the pointer of a deep value that JSON cannot write is exact', () {
      final kind = codec.encode(deepObject()).issuesOrNull!.single.kind as Unexpected;
      final pointer = '${List.generate(15, (_) => '/c~0d/a~1b').join()}/1';

      expect((kind.error as ArgumentError).message, 'The value at "$pointer" is a Object. JSON cannot write it.');
    });
  });

  group('JsonCodec decode', () {
    test('gives Data', () {
      expect(codec.decode(bytesOf('{"a":[1,2.5,"é",null,true]}')).valueOrNull, {
        'a': [1, 2.5, 'é', null, true],
      });
    });

    test('a body that is not JSON is Malformed with the offset', () {
      final issue = codec.decode(bytesOf('{"a":')).issuesOrNull!.single;
      expect(issue.kind, isA<Malformed>().having((k) => k.format, 'format', 'json'));
      expect(issue.status, 400);
      expect(issue.params['offset'], isA<int>());
    });

    test('an empty body and bytes that are not UTF-8 are Malformed', () {
      expect(codec.decode(Uint8List(0)).issuesOrNull!.single.code, 'cadence.malformed');
      expect(codec.decode(Uint8List.fromList([0x22, 0xff, 0x22])).issuesOrNull!.single.code, 'cadence.malformed');
    });

    test('reads arrays and objects to maxDepth, and refuses one level more with its offset', () {
      const max = JsonCodec.maxDepth;
      String nested(int depth) =>
          '${'[{"a":' * (depth ~/ 2)}${'[' * (depth % 2)}1${']' * (depth % 2)}${'}]' * (depth ~/ 2)}';
      expect(codec.decode(bytesOf(nested(max))).isPass, isTrue);
      final issue = codec.decode(bytesOf(nested(max + 1))).issuesOrNull!.singleOrNull!;
      expect(issue.kind, isA<Malformed>().having((k) => k.format, 'format', 'json'));
      // The bracket past the limit comes after (max + 1) ~/ 2 copies of `[{"a":`.
      expect(issue.params['offset'], '[{"a":'.length * ((max + 1) ~/ 2));
    });

    test('the depth ignores brackets in a string, and an escaped quote does not end the string', () {
      final text = '"${'[' * 1000}\\"${'{' * 1000}"';
      expect(codec.decode(bytesOf(text)).valueOrNull, '${'[' * 1000}"${'{' * 1000}');
      expect(codec.decode(bytesOf('[${'"[",' * 600}1]')).isPass, isTrue);
    });

    test('a comma in a string is not a node', () {
      const small = JsonCodec(maxNodes: 10);

      expect(small.decode(utf8.encode('{"a,b,c,d,e,f,g,h,i,j,k":1}')).valueOrNull, isNotNull);
    });

    test('refuses an object with the same key two times, with the offset of the second key', () {
      Checked<Object?> decode(String text) => const JsonCodec().decode(utf8.encode(text));
      final issue = decode('{"n":1,"n":2}').issuesOrNull!.single;
      expect((issue.code, issue.params['offset']), ('cadence.malformed', 7));
      expect(decode('{"n":1,"\\u006e":2}').issuesOrNull, isNotNull, reason: 'an escape is the same key');
      expect(decode('{"a":{"n":1},"b":{"n":2},"c":["n","n"],"d":"n"}').valueOrNull, isNotNull);
      expect(decode('[{"n":1},{"n":2}]').valueOrNull, isNotNull);
      expect(decode('{"a,\\"b":1,"a":2}').valueOrNull, {'a,"b': 1, 'a': 2});
    });

    test('a very deep body fails fast, before the parse', () {
      final watch = Stopwatch()..start();
      final issue = codec.decode(bytesOf('[' * 300000)).issuesOrNull!.singleOrNull!;
      expect((issue.code, issue.params['offset']), ('cadence.malformed', JsonCodec.maxDepth));
      expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    });

    test('a charset other than UTF-8 is Malformed', () {
      expect(codec.decode(bytesOf('1'), charset: 'UTF-8').valueOrNull, 1);
      expect(codec.decode(bytesOf('1'), charset: 'latin1').issuesOrNull!.single.code, 'cadence.malformed');
    });

    test('decode, then encode, gives the same bytes for plain JSON', () {
      const text = '{"a":[1,{"b":null}],"c":"d"}';
      expect(encoded(codec.decode(bytesOf(text)).valueOrNull), text);
    });
  });

  test('the codec accepts application/json and the +json suffix, and its problems are application/problem+json', () {
    expect(codec.mediaType, MediaType.json);
    expect(codec.accepts, contains(const MediaType('application', '*+json')));
    expect(codec.problemType.toString(), 'application/problem+json');
    expect((codec.canDecode, codec.canEncode), (true, true));
  });
}
