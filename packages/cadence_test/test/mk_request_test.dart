import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

typedef Incoming = ({String orderId, List<String> tags, String? note, String name});

Checked<String> readName(ObjectReader f) {
  final name = f.required('name', const TextRule());
  return f.build(name.call);
}

Checked<Incoming> readOrder(RequestReader r) {
  final orderId = r.path('orderId', const TextRule());
  final tags = r.queryOr('tag', const Many(TextRule()), const <String>[]);
  final note = r.header('x-note', const TextRule());
  final name = r.body(const ObjectRule(readName));
  return r.build(() => (orderId: orderId(), tags: tags(), note: note(), name: name()));
}

ClientRequestParts toOrder(Incoming v) => ClientRequestParts(
  path: {'orderId': v.orderId},
  query: {'tag': v.tags},
  headers: {'x-note': ?v.note},
  body: {'name': v.name},
);

const endpoint = Endpoint<Incoming>(
  name: 'RenameOrder',
  method: HttpMethod.put,
  path: '/orders/:orderId',
  incoming: RequestContract<Incoming>(
    name: 'IncomingRenameOrder',
    read: readOrder,
    body: BodyRule.required,
    toRequest: toOrder,
  ),
  authentication: Authentication.none,
  idempotency: Idempotency.notApplicable(reason: 'test'),
  responses: {},
);

RawRequest raw(MkRequest request) => request.toRaw().valueOrNull!;

Future<String> bodyText(RawRequest request) async =>
    utf8.decode((await request.body.bytes(limit: 1 << 20)).valueOrNull!);

void main() {
  group('constructors', () {
    test('get has no body and the default request id', () {
      final request = raw(MkRequest.get('/products/prd_1?include=price'));
      expect(
        (request.method, request.uri.path, request.uri.query),
        (HttpMethod.get, '/products/prd_1', 'include=price'),
      );
      expect(request.body.contentLength, 0);
      expect((request.meta.requestId, request.meta.source), ('req_test', 'mk'));
      expect(request.headers.toMap(), isEmpty);
    });

    test('post encodes the Data with JSON, and adds Content-Type', () async {
      final request = raw(MkRequest.post('/products', data: {'name': 'Lamp', 'price': 12}));
      expect(request.method, HttpMethod.post);
      expect(request.header('content-type'), 'application/json');
      expect(jsonDecode(await bodyText(request)), {'name': 'Lamp', 'price': 12});
    });

    test('any method, and the request id of the test', () {
      final request = MkRequest(HttpMethod.delete, '/products/1').toRaw(requestId: 'req_9').valueOrNull!;
      expect((request.method, request.meta.requestId), (HttpMethod.delete, 'req_9'));
    });
  });

  group('builders', () {
    test('each builder gives a new request, so a base request does not change', () {
      final base = MkRequest.get('/a');
      final changed = base.header('x-a', '1');
      expect(raw(base).headers.toMap(), isEmpty);
      expect(raw(changed).header('x-a'), '1');
    });

    test('header and query add values, and keep the values of the same name', () {
      final request = raw(
        MkRequest.get('/a?tag=x').query('tag', 'y').query('page', 2).header('x-a', 1).header('x-a', 2),
      );
      expect(request.uri.queryParametersAll, {
        'tag': ['x', 'y'],
        'page': ['2'],
      });
      expect(request.headers.values('x-a'), ['1', '2']);
    });

    test('accept, bearer and contentType set their headers', () {
      final request = raw(MkRequest.get('/a').accept('text/csv').accept('application/json').bearer('tok'));
      expect(request.headers.values('accept'), ['application/json']);
      expect(request.header('authorization'), 'Bearer tok');
    });

    test('idempotencyKey and ifMatch set the header, and null removes it', () {
      final request = MkRequest.post('/a').idempotencyKey('k1').ifMatch('"v1"');
      expect((raw(request).header('idempotency-key'), raw(request).header('if-match')), ('k1', '"v1"'));
      final removed = raw(request.idempotencyKey(null).ifMatch(null));
      expect((removed.header('idempotency-key'), removed.header('if-match')), (null, null));
    });

    test('claims give the principal, with sub as the subject', () {
      final principal = raw(MkRequest.get('/a').claims({'sub': 'usr_1', 'scope': 'read'})).principal!;
      expect(principal.subject, 'usr_1');
      expect(principal.claims, {'sub': 'usr_1', 'scope': 'read'});
    });

    test('raw sends the bytes with no encoding, also with Data', () async {
      final request = raw(
        MkRequest.post('/a', data: {'x': 1}).contentType('application/json').raw(utf8.encode('{bad')),
      );
      expect(await bodyText(request), '{bad');
      expect(request.header('content-type'), 'application/json');
    });

    test('contentType chooses the codec of the Data, and stays on the request', () async {
      final request = raw(MkRequest.post('/a', data: {'name': 'Lamp'}).contentType('application/vnd.shop+json'));
      expect(request.header('content-type'), 'application/vnd.shop+json');
      expect(jsonDecode(await bodyText(request)), {'name': 'Lamp'});
    });

    test('a codec that only decodes gives a Fail. Send such a body with raw', () async {
      final codecs = CodecRegistry(const [JsonCodec(), FormCodec()], fallback: const JsonCodec());
      const form = 'application/x-www-form-urlencoded';
      expect(MkRequest.post('/a', data: {'name': 'Lamp'}).contentType(form).toRaw(codecs: codecs).isFail, isTrue);
      final request = MkRequest.post('/a').contentType(form).raw(utf8.encode('name=Lamp')).toRaw(codecs: codecs);
      expect(await bodyText(request.valueOrNull!), 'name=Lamp');
    });

    test('a Content-Type with no codec gives a Fail', () {
      final result = MkRequest.post('/a', data: {'x': 1}).contentType('text/csv').toRaw();
      expect(result.issuesOrNull!.single.code, 'cadence.unsupported_media_type');
    });
  });

  group('of', () {
    test('makes the request from toRequest: path, query, headers and body', () async {
      final request = MkRequest.of(endpoint, (
        orderId: 'ord 1',
        tags: ['a', 'b'],
        note: 'hi',
        name: 'New',
      )).valueOrNull!;
      final sent = raw(request);
      expect(sent.method, HttpMethod.put);
      expect(sent.uri.path, '/orders/ord%201');
      expect(sent.uri.queryParametersAll['tag'], ['a', 'b']);
      expect(sent.header('x-note'), 'hi');
      expect(jsonDecode(await bodyText(sent)), {'name': 'New'});
    });

    test('the app reads the request back to the same value', () async {
      final values = <Incoming>[];
      final app = App.build<Object?, Object?>(
        routes: [Route.of(endpoint, (deps) => RecordingHandler(values))],
        root: null,
      ).valueOrNull!;
      const value = (orderId: 'ord 1', tags: ['a', 'b'], note: 'hi', name: 'New');
      final response = await app.call(raw(MkRequest.of(endpoint, value).valueOrNull!));
      expect(response.status, 204);
      final got = values.single;
      expect((got.orderId, got.note, got.name), (value.orderId, value.note, value.name));
      expect(got.tags, value.tags);
    });

    test('a contract with no toRequest gives a Fail', () {
      const bare = Endpoint<Incoming>(
        name: 'Bare',
        method: HttpMethod.get,
        path: '/orders/:orderId',
        incoming: RequestContract<Incoming>(name: 'IncomingBare', read: readOrder),
        authentication: Authentication.none,
        responses: {},
      );
      final issue = MkRequest.of(bare, (
        orderId: '1',
        tags: const <String>[],
        note: null,
        name: 'x',
      )).issuesOrNull!.single;
      expect((issue.code, issue.at.pointer), ('cadence.required', '/toRequest'));
    });
  });
}

final class RecordingHandler extends ActionHandler<Incoming> {
  RecordingHandler(this.values);
  final List<Incoming> values;

  @override
  Future<Reply> handle(Incoming incoming, RequestContext ctx) async {
    values.add(incoming);
    return const Reply.noContent();
  }
}
