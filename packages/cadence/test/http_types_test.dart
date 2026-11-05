import 'package:cadence/cadence.dart';
import 'package:test/test.dart';

void main() {
  group('Headers', () {
    final headers = Headers.of({
      'Content-Type': 'application/json',
      'Accept': ['application/json', 'application/cbor'],
      'Content-Length': 12,
    });

    test('empty has no headers', () {
      expect(const Headers.empty().isEmpty, isTrue);
      expect(const Headers.empty().entries, isEmpty);
      expect(headers.isEmpty, isFalse);
    });

    test('of makes one entry for each value of an iterable, and text from other values', () {
      expect(headers.entries.map((e) => '${e.key}=${e.value}'), [
        'Content-Type=application/json',
        'Accept=application/json',
        'Accept=application/cbor',
        'Content-Length=12',
      ]);
    });

    test('lookup ignores the case of the name', () {
      expect(headers.first('content-type'), 'application/json');
      expect(headers.values('ACCEPT'), ['application/json', 'application/cbor']);
      expect(headers.contains('content-length'), isTrue);
      expect(headers.contains('x-missing'), isFalse);
      expect(headers.first('x-missing'), isNull);
      expect(headers.values('x-missing'), isEmpty);
    });

    test('the index operator gives the first value, and ignores the case of the name', () {
      final headers = Headers.of({
        'Set-Cookie': ['a=1', 'b=2'],
      });
      expect(headers['set-cookie'], 'a=1');
      expect(headers['SET-COOKIE'], headers.first('set-cookie'));
      expect(headers['etag'], isNull);
    });

    test('the HTTP date functions are part of the public API', () {
      final time = DateTime.utc(1994, 11, 6, 8, 49, 37);
      expect(formatHttpDate(time), 'Sun, 06 Nov 1994 08:49:37 GMT');
      expect(parseHttpDate('Sun, 06 Nov 1994 08:49:37 GMT'), time);
    });

    test('keeps repeated values in order', () {
      final cookies = const Headers.empty().add('Set-Cookie', 'a=1').add('set-cookie', 'b=2');
      expect(cookies.values('Set-Cookie'), ['a=1', 'b=2']);
      expect(cookies.entries.map((e) => e.key), ['Set-Cookie', 'set-cookie']);
    });

    test('set removes the old values and adds the new value at the end', () {
      final changed = headers.set('accept', 'text/html');
      expect(changed.values('Accept'), ['text/html']);
      expect(changed.entries.last.key, 'accept');
      expect(headers.values('Accept'), hasLength(2));
    });

    test('reset removes every value of a name', () {
      expect(headers.reset('ACCEPT').contains('accept'), isFalse);
      expect(headers.reset('ACCEPT').entries, hasLength(2));
    });

    test('addAll appends the other headers', () {
      final all = Headers.of({'A': '1'}).addAll(Headers.of({'B': '2', 'a': '3'}));
      expect(all.values('a'), ['1', '3']);
      expect(all.entries.map((e) => e.key), ['A', 'B', 'a']);
    });

    test('toMap gives lower-case names with all their values', () {
      expect(headers.toMap(), {
        'content-type': ['application/json'],
        'accept': ['application/json', 'application/cbor'],
        'content-length': ['12'],
      });
    });

    test('equality ignores the case of names but not the order or the values', () {
      expect(Headers.of({'A': '1', 'B': '2'}), Headers.of({'a': '1', 'b': '2'}));
      expect(Headers.of({'A': '1'}).hashCode, Headers.of({'a': '1'}).hashCode);
      expect(Headers.of({'A': '1', 'B': '2'}), isNot(Headers.of({'B': '2', 'A': '1'})));
      expect(Headers.of({'A': 'x'}), isNot(Headers.of({'A': 'X'})));
    });

    test('the entries cannot be changed', () {
      expect(() => headers.entries.add(const MapEntry('X', '1')), throwsUnsupportedError);
    });

    test('byteLength counts the UTF-8 bytes of each line', () {
      expect(const Headers.empty().byteLength, 0);
      expect(Headers.of({'A': 'bc'}).byteLength, 1 + 2 + 4);
      expect(Headers.of({'X': 'é'}).byteLength, 1 + 2 + 4);
      expect(headers.byteLength, headers.entries.fold<int>(0, (n, e) => n + e.key.length + e.value.length + 4));
    });

    test('toString shows one line for each header', () {
      expect(Headers.of({'A': '1', 'B': '2'}).toString(), 'A: 1\nB: 2');
    });
  });

  group('HttpMethod', () {
    test('the constants are the upper-case tokens', () {
      expect(
        [
          HttpMethod.get,
          HttpMethod.post,
          HttpMethod.put,
          HttpMethod.head,
          HttpMethod.delete,
          HttpMethod.options,
          HttpMethod.patch,
          HttpMethod.trace,
          HttpMethod.connect,
        ].map((m) => m.value),
        ['GET', 'POST', 'PUT', 'HEAD', 'DELETE', 'OPTIONS', 'PATCH', 'TRACE', 'CONNECT'],
      );
    });

    test('a method that is not standard is equal to the same token', () {
      expect(const HttpMethod('PROPFIND'), const HttpMethod('PROPFIND'));
      expect(const HttpMethod('GET'), HttpMethod.get);
      expect(<HttpMethod>{
        HttpMethod.get,
        HttpMethod(['G', 'E', 'T'].join()),
      }, hasLength(1));
    });
  });

  group('StatusClass', () {
    test('of gives the class of each range', () {
      final cases = {
        99: StatusClass.unknown,
        100: StatusClass.informational,
        199: StatusClass.informational,
        200: StatusClass.success,
        204: StatusClass.success,
        301: StatusClass.redirection,
        400: StatusClass.clientError,
        499: StatusClass.clientError,
        500: StatusClass.serverError,
        599: StatusClass.serverError,
        600: StatusClass.unknown,
        -1: StatusClass.unknown,
      };
      for (final MapEntry(key: status, value: expected) in cases.entries) {
        expect(StatusClass.of(status), expected, reason: '$status');
      }
    });
  });
}
