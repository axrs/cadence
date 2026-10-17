import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:test/test.dart';

import 'support/send.dart';

void main() {
  group('versions', () {
    for (final (name, path, headers, message) in [
      ('a request without a version gets version 1', '/formats/version', <String, String>{}, 'version 1'),
      ('the path /v1 gives version 1', '/v1/formats/version', <String, String>{}, 'version 1'),
      ('the path /v2 gives version 2', '/v2/formats/version', <String, String>{}, 'version 2'),
      ('the header API-Version: 2 gives version 2', '/formats/version', {'api-version': '2'}, 'version 2'),
    ]) {
      test(name, () async {
        final response = await send(HttpMethod.get, path, headers: headers);
        expect(response.status, 200);
        expect(jsonOf(response), {'message': message});
      });
    }

    test('a version that the app does not have gives a problem', () async {
      final response = await send(HttpMethod.get, '/formats/version', headers: {'api-version': '9'});
      expect(response.status, 400, reason: utf8.decode(response.body.bytes!));
    });
  });

  group('codecs', () {
    test('Accept: application/cbor gives the message in CBOR', () async {
      final response = await send(HttpMethod.get, '/formats/codecs', headers: {'accept': 'application/cbor'});
      expect(response.status, 200);
      expect(response.body.contentType, 'application/cbor');
      expect(response.body.bytes, isNotEmpty);
      expect(utf8.decode(response.body.bytes!, allowMalformed: true), contains('the same message in each format'));
    });

    test('Accept: application/json gives the message in JSON', () async {
      final response = await send(HttpMethod.get, '/formats/codecs');
      expect(response.body.contentType, startsWith('application/json'));
      expect(jsonOf(response), {'message': 'the same message in each format'});
    });
  });

  group('CORS', () {
    test('a preflight from the allowed origin gives 204 with the CORS headers', () async {
      final response = await send(
        HttpMethod.options,
        '/nodes/ok',
        headers: {'origin': 'https://app.example', 'access-control-request-method': 'GET'},
      );
      expect(response.status, 204);
      expect(response.headers.first('access-control-allow-origin'), 'https://app.example');
    });

    test('a request from an other origin gets no CORS headers', () async {
      final response = await send(HttpMethod.get, '/nodes/ok', headers: {'origin': 'https://other.example'});
      expect(response.status, 200);
      expect(response.headers.first('access-control-allow-origin'), isNull);
    });
  });

  group('compression', () {
    test('Accept-Encoding: gzip compresses a large body', () async {
      final response = await send(HttpMethod.get, '/formats/compressed', headers: {'accept-encoding': 'gzip'});
      expect(response.body.contentEncoding, 'gzip');
      expect(response.headers.values('vary'), contains('Accept-Encoding'));
      final text = utf8.decode(gzip.decode(response.body.bytes!));
      expect(jsonDecode(text), {'message': 'cadence ' * 250});
    });

    test('a small body, or a request with no Accept-Encoding, is not compressed', () async {
      final small = await send(HttpMethod.get, '/nodes/ok', headers: {'accept-encoding': 'gzip'});
      expect(small.body.contentEncoding, isNull);
      final plain = await send(HttpMethod.get, '/formats/compressed');
      expect(plain.body.contentEncoding, isNull);
    });
  });
}
