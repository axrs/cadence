import 'package:cadence/cadence.dart';
import 'package:test/test.dart';

void main() {
  group('EncodedBody', () {
    test('bytes knows its length and has no stream', () {
      const body = EncodedBody.bytes([1, 2, 3], contentType: 'application/json');
      expect(body.length, 3);
      expect(body.stream, isNull);
      expect(body.contentEncoding, isNull);
      expect(body.fixesMediaType, isFalse);
    });

    test('stream has the length that the caller gives, or null', () {
      final stream = Stream<List<int>>.value([1]);
      expect(EncodedBody.stream(stream, length: 1).length, 1);
      expect(EncodedBody.stream(stream).length, isNull);
      expect(EncodedBody.stream(stream).bytes, isNull);
    });

    test('empty has no bytes and no content type', () {
      expect(EncodedBody.empty.length, 0);
      expect(EncodedBody.empty.contentType, isNull);
    });

    group('contentTypeFor', () {
      test('gives the header, or the content type when there is no header', () {
        const body = EncodedBody.bytes([], contentType: 'application/json');
        expect(body.contentTypeFor(null), 'application/json');
        expect(body.contentTypeFor('application/cbor'), 'application/cbor');
        expect(const EncodedBody.bytes([]).contentTypeFor(null), isNull);
        expect(const EncodedBody.bytes([]).contentTypeFor('text/plain'), 'text/plain');
      });

      test('keeps a content type with a boundary', () {
        const body = EncodedBody.bytes([], contentType: 'multipart/form-data; boundary=abc');
        expect(body.contentTypeFor('multipart/form-data'), 'multipart/form-data; boundary=abc');
      });

      test('keeps a fixed media type, but takes other parameters of the same media type', () {
        const body = EncodedBody.bytes(
          [],
          contentType: 'application/x-www-form-urlencoded; charset=utf-8',
          fixesMediaType: true,
        );
        expect(body.contentTypeFor('application/json'), 'application/x-www-form-urlencoded; charset=utf-8');
        expect(
          body.contentTypeFor('Application/X-WWW-Form-Urlencoded; charset=latin1'),
          'Application/X-WWW-Form-Urlencoded; charset=latin1',
        );
      });
    });
  });

  group('RawResponse', () {
    test('has no headers and an empty body by default', () {
      const response = RawResponse(status: 204);
      expect(response.headers.isEmpty, isTrue);
      expect(response.body.length, 0);
    });

    test('the status getters follow the status class', () {
      const cases = {
        200: (StatusClass.success, true, false, false),
        304: (StatusClass.redirection, false, false, false),
        404: (StatusClass.clientError, false, true, false),
        503: (StatusClass.serverError, false, false, true),
      };
      for (final MapEntry(key: status, value: (statusClass, success, client, server)) in cases.entries) {
        final response = RawResponse(status: status);
        expect(response.statusClass, statusClass, reason: '$status');
        expect(response.isSuccess, success, reason: '$status');
        expect(response.isClientError, client, reason: '$status');
        expect(response.isServerError, server, reason: '$status');
      }
    });

    test('a switch can read the status getters', () {
      String describe(RawResponse response) => switch (response) {
        RawResponse(status: 409) => 'conflict',
        RawResponse(statusClass: StatusClass.clientError) => 'client error',
        RawResponse(isSuccess: true) => 'success',
        _ => 'other',
      };
      expect(describe(const RawResponse(status: 409)), 'conflict');
      expect(describe(const RawResponse(status: 400)), 'client error');
      expect(describe(const RawResponse(status: 201)), 'success');
      expect(describe(const RawResponse(status: 500)), 'other');
    });

    test('toString shows the status, the content type and the length', () {
      const response = RawResponse(
        status: 200,
        headers: Headers.empty(),
        body: EncodedBody.bytes([1, 2], contentType: 'application/json'),
      );
      expect(response.toString(), 'RawResponse(200, application/json, 2 bytes)');
    });

    group('wireHeaders', () {
      test('groups the values of each header by the lowercase name, in their sequence', () {
        final response = RawResponse(
          status: 200,
          headers: Headers.of({'Set-Cookie': 'a=1', 'X-Id': '7'}).add('set-cookie', 'b=2'),
        );

        expect(response.wireHeaders(), {
          'set-cookie': ['a=1', 'b=2'],
          'x-id': ['7'],
        });
      });

      test('adds the content type of the body at the end', () {
        final response = RawResponse(
          status: 200,
          headers: Headers.of({'Content-Type': 'text/plain', 'X-Id': '7'}),
          body: const EncodedBody.bytes([], contentType: 'application/json'),
        );

        expect(
          response.wireHeaders().entries.last,
          isA<MapEntry<String, List<String>>>().having((entry) => entry.key, 'key', 'content-type').having(
            (entry) => entry.value,
            'value',
            ['text/plain'],
          ),
        );
      });

      test('lets the body decide the content type', () {
        final response = RawResponse(
          status: 200,
          headers: Headers.of({'content-type': 'multipart/form-data'}),
          body: const EncodedBody.bytes([], contentType: 'multipart/form-data; boundary=abc'),
        );

        expect(response.wireHeaders()['content-type'], ['multipart/form-data; boundary=abc']);
      });

      test('has no content type if the body and the headers have none', () {
        expect(const RawResponse(status: 204).wireHeaders(), isEmpty);
      });

      test('the content encoding of the body replaces the header', () {
        final response = RawResponse(
          status: 200,
          headers: Headers.of({'Content-Encoding': 'br'}),
          body: const EncodedBody.bytes([], contentEncoding: 'gzip'),
        );

        expect(response.wireHeaders(), {
          'content-encoding': ['gzip'],
        });
      });

      test('gives a new map each time', () {
        const response = RawResponse(status: 200, body: EncodedBody.bytes([], contentType: 'text/plain'));

        response.wireHeaders().remove('content-type');

        expect(response.wireHeaders(), {
          'content-type': ['text/plain'],
        });
      });
    });
  });
}
