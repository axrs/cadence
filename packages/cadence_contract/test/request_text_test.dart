import 'dart:typed_data';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

void main() {
  test('of gives the text of one value of Data', () {
    expect(RequestText.of('a'), 'a');
    expect(RequestText.of(2), '2');
    expect(RequestText.of(true), 'true');
    expect(RequestText.of(DataTimestamp(DateTime.utc(2026, 12, 8))), '2026-12-08T00:00:00.000Z');
    expect(RequestText.of(DataBytes(Uint8List.fromList([1, 2]))), 'AQI=');
    expect(RequestText.of(null), isNull);
    expect(RequestText.of(const ['a']), isNull);
  });

  test('query gives a text, a list of texts, or one text with commas', () {
    expect(RequestText.query(3), '3');
    expect(RequestText.query(const ['a', 'b']), ['a', 'b']);
    expect(RequestText.query(const ['a', 'b'], csv: true), 'a,b');
    expect(RequestText.query(const <Object?>[]), isNull);
    expect(RequestText.query(null), isNull);
    expect(RequestText.query(const ['a', null], csv: true), 'a');
    expect(RequestText.query(const ['a', null]), ['a']);
    expect(RequestText.query(const <Object?>[null]), isNull);
  });

  test('a CSV list with an item that the server reads differently gives an UnsendableText', () {
    for (final items in [
      ['a,b', 'c'],
      [' c', 'd'],
      ['e', 'f '],
    ]) {
      expect(RequestText.query(items, csv: true), isA<UnsendableText>(), reason: '$items');
      expect(RequestText.query(items), items, reason: 'repeated parameters keep each item');
    }
    expect(RequestText.query(const ['a b', 'c'], csv: true), 'a b,c', reason: 'a space inside an item stays');
  });

  test('cookies gives one header value, with no cookie that has no value', () {
    expect(RequestText.cookies({'a': '1', 'b': null, 'c': 2}), 'a=1; c=2');
    expect(RequestText.cookies({'a': null}), isNull);
  });

  test('cookies quotes a value with a space, and leaves out a value that can add a cookie', () {
    expect(RequestText.cookies({'pad': ' v ', 'list': 'a,b', 'plain': 'x'}), 'pad=" v "; list="a,b"; plain=x');
    expect(RequestText.cookies({'session': 'x; admin=1', 'q': 'a"b', 'b': r'a\b', 'n': 'a\nb'}), isNull);
  });
}
