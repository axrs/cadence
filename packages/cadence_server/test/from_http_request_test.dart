import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_server/cadence_server.dart';
import 'package:test/test.dart';

import 'support/round_trip.dart';

void main() {
  group('fromHttpRequest', () {
    group('of a GET with a repeated header', () {
      late RawRequest request;
      late int port;
      setUp(() async {
        final (server, seen) = await serve((_) => const RawResponse(status: 204));
        addTearDown(server.close);
        port = server.port;
        await send(
          server,
          'GET',
          '/notes?tag=a',
          headers: {
            'cookie': ['a=1', 'b=2'],
            'x-forwarded-for': ['203.0.113.7'],
          },
        );
        request = seen.single;
      });

      test('keeps the method and the uri', () {
        expect(request.method, HttpMethod.get);
        expect(request.uri, Uri.parse('http://localhost:$port/notes?tag=a'));
      });

      test('keeps each value of a repeated header', () {
        expect(request.headers.values('cookie'), ['a=1', 'b=2']);
      });

      test('gives the source, the request id and the raw request', () {
        expect(request.meta.source, 'server');
        expect(request.meta.requestId, matches(RegExp(r'^req_[0-9a-f]{24}$')));
        expect(request.meta.raw, isA<HttpRequest>());
      });

      test('gives the address of the socket as the client, because the default trusts no header', () {
        expect(request.meta.clientIp, anyOf('127.0.0.1', '::1'));
      });
    });

    test('a client cannot change the scheme with X-Forwarded-Proto, but a trusted proxy can', () async {
      final (direct, seenDirect) = await serve((_) => const RawResponse(status: 204));
      addTearDown(direct.close);
      final (proxied, seenProxied) = await serve(
        (_) => const RawResponse(status: 204),
        clientIp: const ClientIp.fromForwarded(trustedHops: 1),
      );
      addTearDown(proxied.close);
      const headers = {
        'x-forwarded-proto': ['https'],
        'x-forwarded-for': ['203.0.113.7'],
      };
      await send(direct, 'GET', '/', headers: headers);
      await send(proxied, 'GET', '/', headers: headers);
      expect(seenDirect.single.uri.scheme, 'http');
      expect((seenProxied.single.uri.scheme, seenProxied.single.meta.clientIp), ('https', '203.0.113.7'));
    });
  });
}
