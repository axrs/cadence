import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:test/test.dart';

import 'support/send.dart';

const signedIn = {'authorization': 'Bearer usr_1', 'content-type': 'application/json'};

void main() {
  group('idempotency', () {
    test('the same key and body gives the stored response, and the handler runs one time', () async {
      final headers = {...signedIn, 'idempotency-key': 'showcase-key-replay'};
      final first = await send(HttpMethod.post, '/conventions/orders', headers: headers, body: '{"title":"tea"}');
      expect(first.status, 201);
      final second = await send(HttpMethod.post, '/conventions/orders', headers: headers, body: '{"title":"tea"}');
      expect(second.status, 201);
      expect(second.headers.first('idempotent-replayed'), 'true');
      expect(jsonOf(second), jsonOf(first));
      expect(second.headers.first('location'), first.headers.first('location'));
    });

    test('the same key with an other body gives 422', () async {
      final headers = {...signedIn, 'idempotency-key': 'showcase-key-reused'};
      expect((await send(HttpMethod.post, '/conventions/orders', headers: headers, body: '{"title":"a"}')).status, 201);
      final reused = await send(HttpMethod.post, '/conventions/orders', headers: headers, body: '{"title":"b"}');
      expect(reused.status, 422, reason: utf8.decode(reused.body.bytes!));
    });

    test('a request with no key gives 422', () async {
      final missing = await send(HttpMethod.post, '/conventions/orders', headers: signedIn, body: '{"title":"a"}');
      expect(missing.status, 422, reason: utf8.decode(missing.body.bytes!));
    });
  });

  group('pages', () {
    test('the first page has three colours and a link to the next page', () async {
      final first = await send(HttpMethod.get, '/conventions/colours');
      expect(first.status, 200);
      final body = jsonOf(first)! as Map<String, Object?>;
      expect(body['items'], ['amber', 'black', 'blue']);
      expect((body['page']! as Map)['next'], isA<String>());
      expect(first.headers.first('link'), contains('rel="next"'));
    });

    test('the cursors go through each colour one time', () async {
      final seen = <Object?>[];
      String? next = '/conventions/colours';
      while (next != null) {
        final page = jsonOf(await send(HttpMethod.get, next))! as Map<String, Object?>;
        seen.addAll(page['items']! as List<Object?>);
        final cursor = (page['page']! as Map)['next'] as String?;
        next = cursor == null ? null : '/conventions/colours?cursor=$cursor';
      }
      expect(seen, ['amber', 'black', 'blue', 'cyan', 'green', 'red', 'white']);
    });

    test('a changed cursor gives 422', () async {
      final changed = await send(HttpMethod.get, '/conventions/colours?cursor=abc');
      expect(changed.status, 422);
      expect(utf8.decode(changed.body.bytes!), contains('cadence.invalid_cursor'));
    });
  });

  test('the third request in a minute from one IP address gives 429 with Retry-After', () async {
    final statuses = <int>[];
    await Future.forEach([1, 2, 3], (_) async {
      statuses.add((await send(HttpMethod.get, '/conventions/limited', ip: '203.0.113.9')).status);
    });
    expect(statuses, [200, 200, 429]);
    final refused = await send(HttpMethod.get, '/conventions/limited', ip: '203.0.113.9');
    expect(refused.headers.first('retry-after'), isNotNull);
  });

  test('the limit of one IP address does not count the requests of another address', () async {
    await Future.forEach([1, 2, 3], (_) => send(HttpMethod.get, '/conventions/limited', ip: '203.0.113.11'));
    expect((await send(HttpMethod.get, '/conventions/limited', ip: '203.0.113.10')).status, 200);
  });
}
