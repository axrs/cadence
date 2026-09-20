import 'dart:async';
import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:test/test.dart';

shelf.Request request(
  String method,
  String url, {
  Map<String, Object> headers = const {},
  Object? body,
}) => shelf.Request(method, Uri.parse('http://localhost:8080$url'), headers: headers, body: body);

void main() {
  test('keeps the method, the path and the query', () {
    final raw = fromShelf(request('get', '/caf%C3%A9?tag=a&tag=b&empty='));
    expect(raw.method, HttpMethod.get);
    expect((raw.uri.path, raw.uri.query), ('/caf%C3%A9', 'tag=a&tag=b&empty='));
    expect(raw.uri.queryParametersAll['tag'], ['a', 'b']);
  });

  test('keeps each value of a repeated header, and the cookies', () {
    final raw = fromShelf(
      request(
        'GET',
        '/a',
        headers: {
          'x-repeat': ['one', 'two'],
          'cookie': ['a=1; b=2', 'c=3'],
        },
      ),
    );
    expect(raw.headers.values('X-Repeat'), ['one', 'two']);
    expect(raw.header('x-repeat'), 'one, two');
    expect(raw.cookies, {'a': '1', 'b': '2', 'c': '3'});
  });

  test('gives the body as a stream with the declared length', () async {
    final raw = fromShelf(request('POST', '/a', headers: {'content-type': 'text/plain'}, body: 'hello'));
    expect(raw.body.contentLength, 5);
    expect(utf8.decode((await raw.body.bytes(limit: 1024)).valueOrNull!), 'hello');
  });

  test('does not read the body before the core asks for it', () async {
    var listened = false;
    final controller = StreamController<List<int>>(onListen: () => listened = true);
    final raw = fromShelf(request('POST', '/a', body: controller.stream));
    expect((listened, raw.body.contentLength), (false, null));
    unawaited(controller.close());
    expect((await raw.body.bytes(limit: 1024)).valueOrNull, isEmpty);
    expect(listened, isTrue);
  });

  test('stops the read at the byte limit with PayloadTooLarge', () async {
    final raw = fromShelf(request('POST', '/a', body: Stream.value(List.filled(2048, 1))));
    final read = await raw.body.bytes(limit: 1024);
    expect(read.issuesOrNull!.single.kind, isA<PayloadTooLarge>());
  });

  test('gives a new request id, the source shelf and the original request', () {
    final original = request('GET', '/a');
    final first = fromShelf(original);
    final second = fromShelf(request('GET', '/a'));
    expect(first.meta.requestId, matches(RegExp(r'^req_[0-9a-f]{24}$')));
    expect(first.meta.requestId, isNot(second.meta.requestId));
    expect(SystemPolicy.requestIdPattern.hasMatch(first.meta.requestId), isTrue);
    expect(first.meta.source, 'shelf');
    expect(first.meta.raw, same(original));
  });

  test('keeps the path parameters that the runtime found', () {
    expect(fromShelf(request('GET', '/a')).pathParameters, isEmpty);
    expect(fromShelf(request('GET', '/products/p1'), pathParameters: {'id': 'p1'}).pathParameters, {'id': 'p1'});
  });
}
