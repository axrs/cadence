import 'package:cadence/cadence.dart';
import 'package:test/test.dart';

/// The headers of [headers] as one text, with each name, its value and their sequence.
String _lines(Headers headers) => headers.entries.map((entry) => '${entry.key}=${entry.value}').join(';');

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
    });

    test('lookup of a name that is not in the set gives no value', () {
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
      expect(tryParseHttpDate('Sun, 06 Nov 1994 08:49:37 GMT'), time);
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

    group('lookup in a small set and in a large set', () {
      // A set with more than 32 entries uses an index. Each test runs on both sizes.
      const names = ['Accept', 'X-Id', 'x-ID', 'ETag', 'É-Name', 'K-Kelvin', 'İd', 'ACCEPT', 'accept'];
      Headers build(int copies) => const Headers.empty()
          .addAll(
            Headers.of({
              for (var i = 0; i < copies; i++) 'Fill-$i': 'f$i',
            }),
          )
          .addAll(Headers.of({for (final (i, name) in names.indexed) name: 'v$i'}));
      List<String> expected(Headers headers, String name) => headers.entries
          .where((entry) => entry.key.toLowerCase() == name.toLowerCase())
          .map((entry) => entry.value)
          .toList();

      for (final copies in [0, 40]) {
        final headers = build(copies);
        const lookups = [
          'accept',
          'ACCEPT',
          'Accept',
          'x-id',
          'X-ID',
          'etag',
          'é-name',
          'É-NAME',
          'k-kelvin',
          'i̇d',
          'missing',
          '',
          'fill-3',
          'FILL-39',
        ];

        for (final name in lookups) {
          test('values, first and contains agree with a case fold of "$name", with ${headers.entries.length} '
              'headers', () {
            final values = expected(headers, name);
            expect(headers.values(name), values);
            expect(headers.first(name), values.firstOrNull);
            expect(headers.contains(name), values.isNotEmpty);
          });
        }

        test('repeated names keep the order of their values, with ${headers.entries.length} headers', () {
          expect(headers.values('accept'), ['v0', 'v7', 'v8']);
          expect(headers.values('X-Id'), ['v1', 'v2']);
          expect(headers.first('ACCEPT'), 'v0');
        });

        test('a change to the list of values does not change the set, with ${headers.entries.length} headers', () {
          headers.values('accept').add('changed');
          expect(headers.values('accept'), ['v0', 'v7', 'v8']);
        });

        for (final name in lookups) {
          test('reset agrees with a case fold of "$name", with ${headers.entries.length} headers', () {
            final kept = headers.entries.where((e) => e.key.toLowerCase() != name.toLowerCase());
            expect(headers.reset(name).entries, kept.toList());
          });
        }
      }
    });

    group('a set of 3,000 headers with different names', () {
      final many = Headers.of({
        for (var i = 0; i < 3000; i++) 'X-Header-$i': ['$i', '-$i'],
      });

      for (final i in [0, 7, 1499, 2999]) {
        test('finds the header $i, with any case of the name', () {
          expect(many.values('x-header-$i'), ['$i', '-$i']);
          expect(many.first('X-HEADER-$i'), '$i');
        });
      }

      test('does not find a header that is not in the set', () {
        expect(many.contains('x-header-3000'), isFalse);
      });
    });

    test('a lookup in a set from a change does not use the values of the old set', () {
      final large = Headers.of({'A': List.filled(20, '1')});
      expect(large.values('a'), hasLength(20));
      final changed = large.add('a', '2');
      expect(changed.values('A'), [...List.filled(20, '1'), '2']);
      expect(changed.reset('a').first('a'), isNull);
      expect(large.values('a'), hasLength(20));
    });

    test('setAll is the same as a call of set for each entry, in sequence', () {
      final base = Headers.of({
        'A': '1',
        'b': ['2', '3'],
        'C': '4',
      });
      final values = {'B': 'x', 'D': 'y', 'a': 'z', 'A': 'w'};
      final expected = values.entries.fold(base, (headers, entry) => headers.set(entry.key, entry.value));
      expect(_lines(base.setAll(values)), _lines(expected));
    });

    test('setAll with no values does not change the set', () {
      final base = Headers.of({'A': '1'});
      expect(base.setAll(const {}).entries, base.entries);
    });

    test('resetAll is the same as a call of reset for each name', () {
      final base = Headers.of({
        'A': '1',
        'b': ['2', '3'],
        'C': '4',
        'Server': 'x',
      });
      expect(base.resetAll(['B', 'server']).entries, base.reset('B').reset('server').entries);
      expect(base.resetAll(const []).entries, base.entries);
      expect(base.resetAll(['a', 'B', 'c', 'SERVER']).isEmpty, isTrue);
    });

    test('byteLength counts a surrogate pair as 4 bytes and a lone surrogate as 3 bytes', () {
      expect(Headers.of({'X': '😀'}).byteLength, 1 + 4 + 4);
      expect(Headers.of({'X': '\uD800'}).byteLength, 1 + 3 + 4);
      expect(Headers.of({'X': '\uDC00a\uD800'}).byteLength, 1 + 3 + 1 + 3 + 4);
      expect(Headers.of({'X': '߿ࠀ'}).byteLength, 1 + 2 + 3 + 4);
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
    for (final (status, statusClass) in [
      (99, StatusClass.unknown),
      (100, StatusClass.informational),
      (199, StatusClass.informational),
      (200, StatusClass.success),
      (204, StatusClass.success),
      (301, StatusClass.redirection),
      (400, StatusClass.clientError),
      (499, StatusClass.clientError),
      (500, StatusClass.serverError),
      (599, StatusClass.serverError),
      (600, StatusClass.unknown),
      (-1, StatusClass.unknown),
    ]) {
      test('of gives $statusClass for $status', () {
        expect(StatusClass.of(status), statusClass);
      });
    }
  });
}
