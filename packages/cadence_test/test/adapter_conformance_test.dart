import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// An adapter with no transport. It copies each request to a stream body, as a server does, and adds a `date`.
final class PassThroughAdapter implements AdapterUnderTest {
  App<Object?, Object?>? _app;
  var stopped = false;

  @override
  Set<String> get transportHeaders => {'date'};

  @override
  Future<void> start(App<Object?, Object?> app) async => _app = app;

  @override
  Future<RawResponse> send(RawRequest request) async {
    final copy = RawRequest(
      method: request.method,
      uri: request.uri,
      headers: request.headers,
      body: RequestBody.stream(request.body.read()),
      meta: const RequestMeta(requestId: RequestId('req_transport'), source: 'pass-through'),
    );
    final response = await _app!(copy);
    return RawResponse(status: response.status, headers: response.headers.add('Date', 'today'), body: response.body);
  }

  @override
  Future<void> stop() async => stopped = true;
}

/// An adapter that keeps only the first value of each request header.
final class FirstHeaderAdapter extends PassThroughAdapter {
  @override
  Future<RawResponse> send(RawRequest request) {
    var headers = const Headers.empty();
    for (final MapEntry(:key, :value) in request.headers.entries) {
      if (!headers.contains(key)) headers = headers.add(key, value);
    }
    return super.send(
      RawRequest(method: request.method, uri: request.uri, headers: headers, body: request.body, meta: request.meta),
    );
  }
}

Future<RawResponse> direct(MkRequest request) async =>
    (await conformanceApp().handle(request.toRaw().valueOrNull!)).response;

/// The headers that the echo app gives for a POST with a query, a repeated header and a body.
final echoedHeaders = {
  'x-echo-content-type': ['text/plain'],
  'x-echo-length': ['5'],
  'x-echo-method': ['POST'],
  'x-echo-path': ['/echo/plain'],
  'x-echo-query': ['tag=a&tag=b'],
  'x-echo-x-repeat': ['one', 'two'],
  'x-request-id': ['req_test'],
  ...SecureHeaders.values.map((key, value) => MapEntry(key.toLowerCase(), [value])),
  'api-version': ['1'],
  'vary': ['api-version', 'Origin'],
};

void main() {
  runAdapterConformance('PassThroughAdapter', PassThroughAdapter.new);

  group('the echo app', () {
    group('a POST with a query, a repeated header and a body', () {
      late Map<String, Object?> response;
      setUp(() async {
        final request = MkRequest(
          HttpMethod.post,
          '/echo/plain?tag=a&tag=b',
        ).header('x-repeat', 'one').header('x-repeat', 'two').contentType('text/plain').raw(utf8.encode('hello'));
        response = await comparableResponse(await direct(request));
      });

      test('echoes the method, the path, the query and the headers', () {
        expect(response['status'], 200);
        expect(response['headers'], echoedHeaders);
      });

      test('echoes the body with its content type', () {
        // The value is bytes, not decoded JSON.
        // ignore: prefer-correct-json-casts
        expect((response['contentType'], utf8.decode(response['body']! as List<int>)), ('text/plain', 'hello'));
      });
    });

    test('gives two Set-Cookie headers on /echo/cookies', () async {
      final response = await comparableResponse(await direct(MkRequest.get('/echo/cookies')));
      expect((response['headers']! as Map)['set-cookie'], ['a=1; Path=/', 'b=2; Path=/']);
    });
  });

  group('comparableResponse', () {
    test('ignores the names in ignored, and the case of each name', () async {
      const response = RawResponse(status: 204, headers: Headers.empty());
      final withDate = RawResponse(status: 204, headers: const Headers.empty().add('Date', 'today').add('ETag', '"1"'));
      expect(await comparableResponse(withDate, ignored: {'date'}), {
        'status': 204,
        'headers': {
          'etag': ['"1"'],
        },
        'contentType': null,
        'contentEncoding': null,
        'body': <int>[],
      });
      expect(await comparableResponse(response), isNot(await comparableResponse(withDate, ignored: {'date'})));
    });

    test('replaces the request id of the response in the body', () async {
      final response = RawResponse(
        status: 404,
        headers: const Headers.empty().add('X-Request-Id', 'req_7'),
        body: EncodedBody.bytes(utf8.encode('{"requestId":"req_7"}')),
      );
      // The value is bytes, not decoded JSON.
      // ignore: prefer-correct-json-casts
      final body = (await comparableResponse(response))['body']! as List<int>;
      expect(utf8.decode(body), '{"requestId":"{requestId}"}');
    });

    test('finds an adapter that drops a repeated request header', () async {
      final adapter = FirstHeaderAdapter();
      final app = conformanceApp();
      await adapter.start(app);
      final item = conformanceCases.firstWhere((item) => item.name == 'repeated request headers');
      final ignored = {'x-request-id', ...adapter.transportHeaders};
      final expected = await comparableResponse(await direct(item.request), ignored: ignored);
      final actual = await comparableResponse(await adapter.send(item.request.toRaw().valueOrNull!), ignored: ignored);
      expect(actual, isNot(expected));
      expect((actual['headers']! as Map)['x-echo-x-repeat'], ['one']);
    });
  });

  test('the suite has the cases', () {
    expect(conformanceCases.map((item) => item.name), planCases);
  });
}

/// The names of the cases, in sequence.
const planCases = [
  'a GET with a query that repeats a key',
  'repeated request headers',
  'a cookie',
  'two Set-Cookie headers in the response',
  'a binary CBOR body',
  'a large body of 1 MiB',
  'an empty body',
  'a HEAD',
  'an OPTIONS',
  'a unicode path and query',
  'a path with no route (404)',
  'a method that the path does not allow (405)',
  'an API version in the path',
  'an API version in a header',
  'two API versions that do not agree (400)',
  'a CORS preflight',
  'a request from an allowed origin',
  'a stream of NDJSON items',
  'a stream of CSV rows',
  'a stream that ends with a problem item',
  'a static file',
  'a HEAD of a static file',
  'a range of a static file (206)',
  'a range out of a static file (416)',
  'a static file that did not change (304)',
  'the index of the static files',
  'a dot segment of a static file (404)',
  'a download with Accept-Ranges',
  'a range of a download of bytes (206)',
  'a range of a download stream (206)',
  'a range out of a download (416)',
  'a range of a download with an old If-Range (200)',
  'two ranges of a download (206 multipart)',
  'two ranges of a static file (206 multipart)',
  'the gzip copy of a static file',
];
