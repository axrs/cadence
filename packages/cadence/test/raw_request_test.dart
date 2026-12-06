import 'dart:async';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

const meta = RequestMeta(requestId: RequestId('req_1'), source: 'test');

RawRequest request({Headers headers = const Headers.empty(), RequestBody? body}) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse('/products/prd_1?include=images'),
  headers: headers,
  body: body ?? RequestBody.empty(),
  meta: meta,
);

void main() {
  group('RequestBody.bytes', () {
    test('an empty body gives no bytes', () async {
      final body = RequestBody.empty();
      expect(body.contentLength, 0);
      expect((await body.bytes(limit: 0)).valueOrNull, isEmpty);
    });

    test('a body in memory gives its bytes up to the limit', () async {
      final body = RequestBody.bytes([1, 2, 3]);
      expect(body.contentLength, 3);
      expect((await body.bytes(limit: 3)).valueOrNull, [1, 2, 3]);
    });

    test('a body in memory over the limit gives PayloadTooLarge', () async {
      final issue = (await RequestBody.bytes([1, 2, 3]).bytes(limit: 2)).issuesOrNull!.single;
      expect(issue.code, 'cadence.payload_too_large');
      expect(issue.status, 413);
      expect(issue.params, {'limit': 2});
      expect(issue.pointer, '/body');
    });

    test('a stream gives all of its chunks', () async {
      final body = RequestBody.stream(
        Stream.fromIterable([
          [1, 2],
          [3],
        ]),
      );
      expect(body.contentLength, isNull);
      expect((await body.bytes(limit: 10)).valueOrNull, [1, 2, 3]);
    });

    test('a stream over the limit gives PayloadTooLarge and stops the read', () async {
      var cancelled = false;
      final controller = StreamController<List<int>>(onCancel: () => cancelled = true);
      controller.onListen = () => List.filled(5, [1, 2, 3]).forEach(controller.add);
      final checked = await RequestBody.stream(controller.stream).bytes(limit: 4);
      expect(checked.issuesOrNull!.single.code, 'cadence.payload_too_large');
      expect(cancelled, isTrue);
    });

    test('a declared length over the limit fails before the read', () async {
      var listened = false;
      final controller = StreamController<List<int>>(onListen: () => listened = true);
      final checked = await RequestBody.stream(controller.stream, contentLength: 100).bytes(limit: 10);
      expect(checked.issuesOrNull!.single.code, 'cadence.payload_too_large');
      expect(listened, isFalse);
    });

    test('an error in the stream gives Unexpected and does not throw', () async {
      final stream = Stream<List<int>>.error(StateError('connection reset'));
      final issue = (await RequestBody.stream(stream).bytes(limit: 10)).issuesOrNull!.single;
      expect(issue.code, 'cadence.unexpected');
      expect((issue.kind as Unexpected).error, isA<StateError>());
    });

    test('a second call gives the same result and does not read the stream again', () async {
      final body = RequestBody.stream(Stream.value([1, 2]));
      final first = await body.bytes(limit: 10);
      final second = await body.bytes(limit: 10);
      expect(second.valueOrNull, same(first.valueOrNull));
    });

    test('a second call with a smaller limit gives PayloadTooLarge, so a first read cannot remove a limit', () async {
      final body = RequestBody.stream(Stream.value([1, 2, 3]));
      expect((await body.bytes(limit: 10)).valueOrNull, [1, 2, 3]);
      expect((await body.bytes(limit: 2)).issuesOrNull!.single.kind, isA<PayloadTooLarge>());
      expect((await body.bytes(limit: 3)).valueOrNull, [1, 2, 3]);
    });

    test('the bytes cannot be changed', () async {
      final bytes = (await RequestBody.bytes([1]).bytes(limit: 1)).valueOrNull!;
      expect(() => bytes[0] = 2, throwsUnsupportedError);
    });

    test('read gives the bytes as a stream', () async {
      expect(await RequestBody.bytes([1, 2]).read().expand((c) => c).toList(), [1, 2]);
    });
  });

  group('header', () {
    test('folds repeated values with a comma', () {
      final repeated = request(
        headers: Headers.of({
          'Accept': ['application/json', 'application/cbor'],
        }),
      );
      final joined = request(headers: Headers.of({'accept': 'application/json, application/cbor'}));
      expect(repeated.header('ACCEPT'), 'application/json, application/cbor');
      expect(repeated.header('accept'), joined.header('accept'));
    });

    test('gives null when the header is not there', () {
      expect(request().header('accept'), isNull);
    });
  });

  group('cookies', () {
    test('reads the pairs of every Cookie header', () {
      final req = request(
        headers: Headers.of({
          'Cookie': ['session=abc; theme=dark', 'lang=en'],
        }),
      );
      expect(req.cookies, {'session': 'abc', 'theme': 'dark', 'lang': 'en'});
    });

    test('the first value of a name applies', () {
      expect(request(headers: Headers.of({'cookie': 'a=1; a=2'})).cookies, {'a': '1'});
    });

    test('removes double quotes and keeps an = in the value', () {
      expect(request(headers: Headers.of({'cookie': 'a="x y"; b=k=v'})).cookies, {'a': 'x y', 'b': 'k=v'});
    });

    test('ignores parts without a name or an =', () {
      expect(request(headers: Headers.of({'cookie': 'flag; =x; ; c=3'})).cookies, {'c': '3'});
    });

    test('is empty without a Cookie header, and cannot be changed', () {
      expect(request().cookies, isEmpty);
      expect(() => request().cookies['a'] = '1', throwsUnsupportedError);
    });
  });

  group('RawRequest', () {
    test('has no path parameters and no principal by default', () {
      final req = request();
      expect(req.pathParameters, isEmpty);
      expect(req.principal, isNull);
      expect(req.uri.queryParameters, {'include': 'images'});
      expect(req.meta.requestId, 'req_1');
    });

    group('copyWith with the path parameters and the principal', () {
      final req = request();
      final copy = req.copyWith(
        pathParameters: {'productId': 'prd_1'},
        principal: const Principal(subject: 'usr_1', claims: {'scope': 'read'}),
      );

      test('changes the path parameters and the principal', () {
        expect(copy.pathParameters, {'productId': 'prd_1'});
        expect(copy.principal!.subject, 'usr_1');
        expect(copy.principal!.claims, {'scope': 'read'});
      });

      test('keeps the body and the meta', () {
        expect(copy.body, same(req.body));
        expect(copy.meta, same(req.meta));
      });

      test('with no arguments keeps the principal', () {
        expect(copy.copyWith().principal, same(copy.principal));
      });
    });
  });

  test('withRequestId and withDeadline keep the client IP', () {
    const meta = RequestMeta(requestId: RequestId('req_1'), source: 'test', clientIp: '203.0.113.7');
    final deadline = DateTime.utc(2026, 12, 7);
    expect(meta.withRequestId('req_2').clientIp, '203.0.113.7');
    expect(meta.withDeadline(deadline).clientIp, '203.0.113.7');
    expect(const RequestMeta(requestId: RequestId('req_1'), source: 'test').clientIp, isNull);
  });
}
