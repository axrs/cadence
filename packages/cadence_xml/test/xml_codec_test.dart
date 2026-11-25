import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:cadence_xml/cadence_xml.dart';
import 'package:test/test.dart';

const codec = XmlCodec();

const _head = '<?xml version="1.0" encoding="UTF-8"?>';

String encoded(Object? data) => utf8.decode(codec.encode(data).valueOrNull!.bytes!);

Checked<Object?> decoded(String text) => codec.decode(Uint8List.fromList(utf8.encode(text)));

const fromText = ParseContext(coercion: .fromText);

void main() {
  runCodecConformance(
    'XmlCodec',
    CodecUnderTest(
      codec,
      limitedTo: (n) => XmlCodec(maxNodes: n),
      keysLimitedTo: (n) => XmlCodec(maxKeysPerObject: n),
      decodedAs: _texts,
    ),
  );

  test('the media types are application/xml and application/problem+xml, and the Data is text only', () {
    expect('${codec.mediaType}', 'application/xml');
    expect('${codec.problemType}', 'application/problem+xml');
    expect(codec.accepts.map((type) => '$type'), containsAll(['application/xml', 'text/xml', 'application/*+xml']));
    expect((codec.canDecode, codec.canEncode, codec.textOnly), (true, true, true));
  });

  test('an empty object and an empty map survive the round trip', () {
    final data = decoded(encoded({'opts': <String, Object?>{}, 'meta': <String, Object?>{}})).valueOrNull;
    final rule = ObjectRule((f) {
      final opts = f.required('opts', const MapOf(TextRule()));
      final meta = f.required('meta', ObjectRule((m) => m.build(() => 'empty')));
      return f.build(() => (opts.value, meta.value));
    });
    final (opts, meta) = rule.parse(data, context: const ParseContext(coercion: .fromText)).valueOrNull!;
    expect(opts, isEmpty);
    expect(meta, 'empty');
  });

  group('encode', () {
    test('a map gives elements, a list gives <i> elements, in the root <data>', () {
      expect(
        encoded({
          'id': 'prd_1',
          'tags': ['a', 'b'],
          'price': {'amount': '19.95', 'currency': 'AUD'},
        }),
        '$_head<data><id>prd_1</id><tags><i>a</i><i>b</i></tags>'
        '<price><amount>19.95</amount><currency>AUD</currency></price></data>',
      );
    });

    test('the values are texts, as in JSON', () {
      expect(
        encoded({
          'count': 3,
          'big': BigInt.parse('123456789012345678901234567890'),
          'ratio': 0.5,
          'on': true,
          'at': DataTimestamp(DateTime.utc(2026, 12, 6, 1, 2, 3)),
          'image': DataBytes([0, 255]),
          'price': DataDecimal(BigInt.from(1990), 2),
        }),
        '$_head<data><count>3</count><big>123456789012345678901234567890</big><ratio>0.5</ratio><on>true</on>'
        '<at>2026-12-06T01:02:03.000Z</at><image>AP8=</image><price>19.90</price></data>',
      );
    });

    test('null has xsi:nil, and an empty text, list or map is an empty element', () {
      expect(
        encoded({'a': null, 'b': '', 'c': <Object?>[], 'd': <String, Object?>{}}),
        '$_head<data xmlns:xsi="${XmlCodec.xsiNamespace}"><a xsi:nil="true"/><b/><c/><d/></data>',
      );
      expect(encoded(null), '$_head<data xmlns:xsi="${XmlCodec.xsiNamespace}" xsi:nil="true"/>');
    });

    test('the markup characters are escaped', () {
      expect(encoded({'q': 'a < b & "c" >\r'}), '$_head<data><q>a &lt; b &amp; "c" &gt;&#13;</q></data>');
    });

    test('a key that is not an XML name, or that is reserved, gives an entry element, and the decoder reads it', () {
      final data = {
        '1st': '1',
        'my key': {'xmlKey': '2', 'i': '3'},
        'entry': '4',
        'tab\tand "quote"': '5',
      };
      final text = encoded(data);
      expect(text, contains('<entry key="1st">1</entry>'));
      expect(text, contains('<entry key="tab&#9;and &quot;quote&quot;">5</entry>'));
      expect(text, contains('<entry>4</entry>'));
      expect(codec.decode(Uint8List.fromList(utf8.encode(text))).valueOrNull, data);
    });

    test('a character that XML 1.0 does not allow becomes U+FFFD, also in a key', () {
      final text = encoded({'a': 'x\u0000y\uD800', 'k\u0001': 'z'});
      expect(text, contains('<a>x\uFFFDy\uFFFD</a>'));
      expect(text, contains('<entry key="k\uFFFD">z</entry>'));
      expect(codec.decode(Uint8List.fromList(utf8.encode(text))).valueOrNull, {'a': 'x\uFFFDy\uFFFD', 'k\uFFFD': 'z'});
    });

    for (final (name, data, message) in [
      ('a number that is not finite', [double.nan], '"/0"'),
    ]) {
      test('$name fails with an internal issue at its pointer', () {
        final kind = (codec.encode(data) as Fail).issues.single.kind as Unexpected;
        expect('${kind.error}', contains(message));
      });
    }

    test('the pointer of a deep value that XML cannot write is exact', () {
      Object? data = [1, double.infinity];
      for (var level = 0; level < 30; level++) {
        data = {level.isEven ? 'a/b' : 'c~d': data};
      }
      final kind = codec.encode(data).issuesOrNull!.single.kind as Unexpected;
      final pointer = '${List.generate(15, (_) => '/c~0d/a~1b').join()}/1';

      expect((kind.error as ArgumentError).message, 'The number at "$pointer" is not finite. XML cannot write it.');
    });
  });

  test('a comment and the XML declaration are not nodes', () {
    const small = XmlCodec(maxNodes: 4);

    final data = small.decode(
      Uint8List.fromList(utf8.encode('<?xml version="1.0"?><data><i>1</i><i/><!-- c --></data>')),
    );

    expect(data.valueOrNull, ['1', '']);
  });

  test('a problem has the root problem in the namespace of RFC 9457', () {
    final body = codec.encodeProblem({
      'status': 422,
      'issues': [
        {'code': 'cadence.required'},
      ],
    });

    expect(
      utf8.decode(body.valueOrNull!.bytes!),
      '$_head<problem xmlns="urn:ietf:rfc:7807"><status>422</status><issues><i><code>cadence.required</code></i>'
      '</issues></problem>',
    );
  });

  group('decode', () {
    test('gives texts, lists, maps and null', () {
      final data = decoded(
        '<?xml version="1.0"?><data xmlns:xsi="${XmlCodec.xsiNamespace}">\n'
        '  <id>prd_1</id>\n  <tags><i>a</i><i><![CDATA[<b>]]></i></tags>\n'
        '  <price><amount>19.95</amount></price>\n  <note xsi:nil="true"/>\n  <empty/>\n</data>',
      ).valueOrNull;
      expect(data, {
        'id': 'prd_1',
        'tags': ['a', '<b>'],
        'price': {'amount': '19.95'},
        'note': null,
        'empty': '',
      });
    });

    test('xsi:nil with 1 or with spaces is also null', () {
      final data = decoded(
        '<data xmlns:xsi="${XmlCodec.xsiNamespace}"><a xsi:nil="1"/><b xsi:nil=" true "/><c xsi:nil="0"/></data>',
      ).valueOrNull;
      expect(data, {'a': null, 'b': null, 'c': ''});
    });

    test('each Data value comes back after encode, decode and a parse with Coercion.fromText', () {
      final value = {
        'count': 3,
        'ratio': 0.25,
        'on': false,
        'note': null,
        'tags': <Object?>[],
        'name': 'Mug & co <1>',
      };
      const rule = ObjectRule(_read);
      final back = rule.parse(decoded(encoded(value)).valueOrNull, context: fromText);
      expect(back.valueOrNull, value);
    });

    for (final (name, text) in [
      ('a body that is not XML', '<data><a></data>'),
      ('two root elements', '<data/><data/>'),
      ('a DTD', '<!DOCTYPE data [<!ENTITY x "y">]><data>&x;</data>'),
      ('mixed content', '<data>text<a>1</a></data>'),
      ('a key two times', '<data><a>1</a><a>2</a></data>'),
    ]) {
      test('$name gives Malformed (400)', () {
        final kind = (decoded(text) as Fail).issues.single.kind as Malformed;
        expect(kind.format, 'xml');
      });
    }

    test('a charset that is not UTF-8 gives Malformed', () {
      expect(codec.decode(Uint8List.fromList(utf8.encode('<data/>')), charset: 'latin1'), isA<Fail<Object?>>());
    });
  });
}

Checked<Map<String, Object?>> _read(ObjectReader f) {
  final count = f.required('count', const Integer());
  final ratio = f.required('ratio', const Number());
  final on = f.required('on', const Flag());
  final note = f.nullable('note', const TextRule());
  final tags = f.required('tags', const Many(TextRule()));
  final name = f.required('name', const TextRule());
  return f.build(
    () => {
      'count': count.value,
      'ratio': ratio.value,
      'on': on.value,
      'note': note.value,
      'tags': tags.value,
      'name': name.value,
    },
  );
}

/// The Data of [data] with each scalar as its text, as an XML body gives it.
Object? _texts(Object? data) => switch (data) {
  final Map<String, Object?> map => {for (final MapEntry(:key, :value) in map.entries) key: _texts(value)},
  final List<Object?> list => [for (final item in list) _texts(item)],
  null => null,
  _ => '$data',
};
