import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

const codec = FormCodec();

Checked<Object?> decode(String text, {String? charset}) => codec.decode(utf8.encode(text), charset: charset);

Checked<String> readName(ObjectReader f) {
  final name = f.required('name', const TextRule());
  f.required('age', const Integer(min: 0));
  return f.build(name.call);
}

void main() {
  test('gives a map of texts', () {
    expect(decode('name=Ada&city=Sydney').valueOrNull, {'name': 'Ada', 'city': 'Sydney'});
  });

  test('decodes + as a space, and percent escapes as UTF-8', () {
    expect(decode('q=caf%C3%A9+au+lait&a%26b=1%3D2').valueOrNull, {'q': 'café au lait', 'a&b': '1=2'});
  });

  test('a name that occurs more than one time has a list, in the order of the body', () {
    expect(decode('tag=a&x=1&tag=b&tag=c').valueOrNull, {
      'tag': ['a', 'b', 'c'],
      'x': '1',
    });
  });

  test('a name with no = has an empty value, and empty parts are ignored', () {
    expect(decode('&flag&&a=&b=1&').valueOrNull, {'flag': '', 'a': '', 'b': '1'});
  });

  test('an empty body is an empty map', () {
    expect(codec.decode(Uint8List(0)).valueOrNull, isEmpty);
  });

  test('a bad percent escape is Malformed, with the offset of its part', () {
    final issue = decode('a=1&b=%zz').issuesOrNull!.single;
    expect(issue.kind, isA<Malformed>().having((k) => k.format, 'format', 'form'));
    expect(issue.params['offset'], 4);
    expect(issue.status, 400);
  });

  test('escaped bytes that are not UTF-8, and raw bytes that are not UTF-8, are Malformed', () {
    expect(decode('a=%FF').issuesOrNull!.single.code, 'cadence.malformed');
    expect(codec.decode(Uint8List.fromList([0x61, 0x3d, 0xff])).issuesOrNull!.single.code, 'cadence.malformed');
  });

  test('a charset other than UTF-8 or US-ASCII is Malformed', () {
    expect(decode('a=1', charset: 'US-ASCII').valueOrNull, {'a': '1'});
    expect(decode('a=1', charset: 'iso-8859-1').issuesOrNull!.single.code, 'cadence.malformed');
  });

  test('a schema with the coercion fromText reads the texts', () {
    final data = decode('name=Ada&age=36').valueOrNull;
    const context = ParseContext(coercion: Coercion.fromText);
    expect(const ObjectRule(readName).parse(data, context: context).valueOrNull, 'Ada');
  });

  test('encode is an internal issue, because the codec decodes only', () {
    final issue = codec.encode({'a': '1'}).issuesOrNull!.single;
    expect(issue.status, 500);
    expect((issue.kind as Unexpected).error, isA<UnsupportedError>());
  });

  test('the media types', () {
    expect(codec.mediaType.toString(), 'application/x-www-form-urlencoded');
    expect(codec.accepts, {MediaType.form});
    expect(codec.problemType, MediaType.problemJson);
  });

  test('the codec decodes, but it does not encode', () {
    expect((codec.canDecode, codec.canEncode), (true, false));
  });
}
