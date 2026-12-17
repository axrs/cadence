import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence/cadence.dart' as cadence;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:cadence_treble/src/problem_reader.dart' show issueOfData;
import 'package:test/test.dart';
import 'package:treble/mock.dart';
import 'package:treble/treble.dart' as treble;

import 'support/products.dart';

/// A wire that gives the same failure for each request.
final class _FailingWire implements treble.Wire {
  const _FailingWire(this.failure);
  final treble.HttpFailure failure;

  @override
  Future<treble.Result<treble.Response>> send(treble.Request request) async => treble.Err(failure);
}

/// A 409 problem with a body issue and a query warning.
final _conflict = MkAnswer(
  status: 409,
  headers: treble.Headers.of({'content-type': 'application/problem+json', 'retry-after': '3'}),
  body: utf8.encode(
    jsonEncode({
      'type': 'about:blank',
      'title': 'Conflict',
      'status': 409,
      'requestId': 'req_9',
      'issues': [
        {
          'code': 'shop.sku_taken',
          'source': 'body',
          'pointer': '/body/lines/0/sku',
          'params': {'sku': 'A-1'},
        },
        {'code': 'cadence.deprecated_field', 'source': 'query', 'pointer': '/query/a~1b', 'severity': 'warning'},
      ],
    }),
  ),
);

/// A codec that writes the body as the text `cbor`, with the media type `application/cbor`.
final class _MkCborCodec implements cadence.Codec {
  const _MkCborCodec();

  @override
  cadence.MediaType get mediaType => const cadence.MediaType('application', 'cbor');

  @override
  Set<cadence.MediaType> get accepts => {mediaType};

  @override
  cadence.MediaType get problemType => mediaType;

  @override
  bool get canDecode => false;

  @override
  bool get canEncode => true;

  @override
  bool get textOnly => false;

  @override
  Checked<Object?> decode(Uint8List bytes, {String? charset, Map<String, String> parameters = const {}}) =>
      const Pass(null);

  @override
  Checked<cadence.EncodedBody> encode(Object? data) =>
      Pass(cadence.EncodedBody.bytes(utf8.encode('cbor'), contentType: mediaType.essence));
}

/// A text-only codec, as XML is: it reads a JSON body with each number and boolean as a text.
final class _MkTextCodec implements cadence.Codec {
  const _MkTextCodec();

  @override
  cadence.MediaType get mediaType => const cadence.MediaType('application', 'xml');

  @override
  Set<cadence.MediaType> get accepts => {mediaType};

  @override
  cadence.MediaType get problemType => mediaType;

  @override
  bool get canDecode => true;

  @override
  bool get canEncode => false;

  @override
  bool get textOnly => true;

  @override
  Checked<Object?> decode(Uint8List bytes, {String? charset, Map<String, String> parameters = const {}}) =>
      Pass(_texts(jsonDecode(utf8.decode(bytes))));

  static Object? _texts(Object? value) => switch (value) {
    final Map<String, Object?> map => {for (final MapEntry(:key, :value) in map.entries) key: _texts(value)},
    final List<Object?> list => [for (final item in list) _texts(item)],
    null => null,
    _ => '$value',
  };

  @override
  Checked<cadence.EncodedBody> encode(Object? data) => Fail(Issues.single(const Unexpected('no encoder')));
}

/// The count of the stock of a product, with a number and a boolean.
final class _Stock {
  const _Stock(this.count, this.ok);
  final int count;
  final bool ok;

  static const contract = Contract<_Stock>(name: 'Stock', schema: ObjectRule(_read), toData: _toData);

  static Checked<_Stock> _read(ObjectReader f) {
    final (count, ok) = (f.required('count', const Integer()), f.required('ok', const Flag()));
    return f.build(() => _Stock(count.value, ok.value));
  }

  static Object? _toData(_Stock s) => {'count': s.count, 'ok': s.ok};
}

/// The tags of a search, sent as one CSV query parameter.
final class _Tags {
  const _Tags(this.tags);
  final List<String> tags;

  static Checked<_Tags> _read(RequestReader r) => r.build(() => const _Tags([]));

  static ClientRequestParts _toRequest(_Tags v) =>
      ClientRequestParts(query: {'tags': ?RequestText.query(v.tags, csv: true)});

  static const contract = RequestContract<_Tags>(name: 'IncomingTags', read: _read, toRequest: _toRequest);
}

/// `GET /search?tags=a,b`.
const _search = Endpoint<_Tags>.get(
  '/search',
  name: 'Search',
  incoming: _Tags.contract,
  authentication: .none,
  responses: {204: ResponseSpec.empty()},
);

/// [putProduct] with a body in one of the media types [consumes].
Endpoint<IncomingProduct> _putAs(Set<String> consumes) => Endpoint<IncomingProduct>.put(
  '/products/:id',
  name: 'PutProduct',
  incoming: IncomingProduct.contract,
  authentication: .none,
  consumes: consumes,
  responses: const {200: ResponseSpec.of(OutgoingProduct.contract)},
);

void main() {
  late MkWire wire;
  late CadenceClient client;
  final deprecated = <String>[];

  setUp(() {
    wire = MkWire();
    deprecated.clear();
    client = CadenceClient(
      api: treble.Api(base: Uri.parse('https://shop.test/v1'), wire: wire),
      apiVersion: '2',
      retry: const ClientRetry.none(),
      onDeprecation: (endpoint, meta) => deprecated.add('$endpoint ${meta.sunset}'),
    );
  });

  group('a call of GetProduct with every part', () {
    late Answered<Object?> answered;
    late MkQuery query;
    setUp(() async {
      wire.next(
        MkAnswer.json(200, {'id': 'prd 1', 'name': 'Lamp'}).copyWith(
          headers: treble.Headers.of({
            'content-type': 'application/json',
            'etag': '"v1"',
            'x-request-id': 'req_1',
            'location': '/v1/products/prd%201',
          }),
        ),
      );
      final result = await getProduct(
        client,
        const IncomingProduct('prd 1', include: ['images', 'prices']),
        ifNoneMatch: '"v0"',
        fields: ['id', 'name'],
        excludeFields: ['name.short'],
      );
      answered = (result as treble.Ok<EndpointResponse>).value as Answered<Object?>;
      query = wire.take().valueOrNull!;
    });

    test('the contract reads the body of a 200', () {
      final product = answered.body! as OutgoingProduct;
      expect((answered.status, product.id, product.name), (200, 'prd 1', 'Lamp'));
    });

    test('the meta has the etag, the request id and the location against the base', () {
      expect((answered.meta.etag, answered.meta.requestId), ('"v1"', 'req_1'));
      expect(answered.meta.location, Uri.parse('https://shop.test/v1/products/prd%201'));
    });

    test('sends the method, the path and the query of toRequest', () {
      expect((query.method, query.uri.path), (treble.HttpMethod.get, '/v1/products/prd%201'));
      expect(query.uri.queryParametersAll['include'], ['images', 'prices']);
      expect(query.uri.queryParameters['fields'], 'id,name,-name.short');
    });

    test('sends the headers of the client and of the call', () {
      final headers = query.headers;
      expect(
        (headers.first('x-tenant'), headers.first('if-none-match'), headers.first('api-version')),
        ('shop_1', '"v0"', '2'),
      );
      expect(headers.first('accept'), 'application/json, application/problem+json');
    });
  });

  test('a field that the contract does not read is ignored, so a newer server does not break the client', () async {
    wire.next(MkAnswer.json(200, {'id': 'prd_1', 'name': 'Lamp', 'colour': 'red'}));
    final result = await getProduct(client, const IncomingProduct('prd_1'));
    final answered = (result as treble.Ok<EndpointResponse>).value as Answered<Object?>;
    expect((answered.body! as OutgoingProduct).name, 'Lamp');
  });

  test('a body is encoded with the codec of the client', () async {
    wire.next(MkAnswer.json(200, {'id': 'prd_1', 'name': 'Desk'}));
    await putProduct(client, const IncomingProduct('prd_1', name: 'Desk'), ifMatch: '"v3"');
    final query = wire.take().valueOrNull!;
    expect(query.method, treble.HttpMethod.put);
    expect(query.headers.first('if-match'), '"v3"');
    expect(jsonDecode(query.text.valueOrNull!), {'name': 'Desk'});
    expect(query.headers.first('content-type'), startsWith('application/json'));
  });

  test('a status with ResponseSpec.empty and a 304 give NoBody', () async {
    wire
      ..next(MkAnswer(status: 202))
      ..next(MkAnswer(status: 304, headers: treble.Headers.of({'etag': '"v1"'})));
    final accepted = await getProduct(client, const IncomingProduct('prd_1'));
    final notModified = await getProduct(client, const IncomingProduct('prd_1'));
    expect(accepted.valueOrNull, isA<NoBody>().having((r) => r.status, 'status', 202));
    expect(notModified.valueOrNull, isA<NoBody>().having((r) => r.meta.etag, 'etag', '"v1"'));
  });

  group('a problem body', () {
    late ProblemResponse problem;
    setUp(() async {
      wire.next(_conflict);
      problem = (await getProduct(client, const IncomingProduct('prd_1'))).valueOrNull! as ProblemResponse;
    });

    test('gives the status, the request id, the wait and the data', () {
      expect(
        (problem.status, problem.meta.requestId, problem.meta.retryAfter),
        (409, 'req_9', const Duration(seconds: 3)),
      );
      expect(problem.data!['title'], 'Conflict');
    });

    test('gives an issue with the source, the pointer and the params', () {
      final taken = problem.issues.first;
      expect((taken.code, taken.source, taken.pointer), ('shop.sku_taken', IssueSource.body, '/body/lines/0/sku'));
      expect(taken.params, {'sku': 'A-1'});
      expect(taken.at, IssuePath.body / 'lines' / 0 / 'sku');
      expect(taken.kind, isA<UnknownIssue>().having((k) => k.status, 'status', 409));
    });

    test('gives a warning with an escaped pointer', () {
      final warning = problem.issues.last;
      expect((warning.pointer, warning.severity), ('/query/a~1b', Severity.warning));
    });
  });

  test('a status of 400 or more with a body that is not a problem gives UnreadableProblem', () async {
    wire.next(
      MkAnswer(
        status: 502,
        headers: treble.Headers.of({'content-type': 'text/html'}),
        body: utf8.encode('<h1>Bad gateway</h1>'),
      ),
    );
    final problem = (await getProduct(client, const IncomingProduct('prd_1'))).valueOrNull! as ProblemResponse;
    expect(
      problem.issues.single.kind,
      const UnreadableProblem(502, contentType: 'text/html', snippet: '<h1>Bad gateway</h1>'),
    );
    expect(problem.data, isNull);
  });

  test('an undocumented status and a body that the contract refuses give UnexpectedResponse', () async {
    wire
      ..next(MkAnswer(status: 201))
      ..next(MkAnswer.json(200, {'id': ''}));
    final undocumented = await getProduct(client, const IncomingProduct('prd_1'));
    final refused = await getProduct(client, const IncomingProduct('prd_1'));
    expect((undocumented as treble.Err).failure, isA<UnexpectedResponse>().having((f) => f.status, 'status', 201));
    final failure = (refused as treble.Err).failure as UnexpectedResponse;
    expect(failure.cause, isA<Issues>().having((i) => i.length, 'length', 2));
  });

  test('a deprecated endpoint is reported to onDeprecation', () async {
    wire.next(
      MkAnswer.json(200, {'id': 'prd_1', 'name': 'Lamp'}).copyWith(
        headers: treble.Headers.of({
          'content-type': 'application/json',
          'deprecation': 'true',
          'sunset': 'Sat, 01 Jan 2028 00:00:00 GMT',
        }),
      ),
    );
    await getProduct(client, const IncomingProduct('prd_1'));
    expect(deprecated, ['GetProduct Sat, 01 Jan 2028 00:00:00 GMT']);
  });

  for (final id in ['', '.', '..', '../orders', 'a/../b', r'..\orders', '..;x', '.;x/y']) {
    test("the path value '$id' gives InvalidRequestFailure, and sends no request", () async {
      final result = await getProduct(client, IncomingProduct(id));
      expect((result as treble.Err).failure, isA<treble.InvalidRequestFailure>());
      expect(wire.take(), isA<treble.Err<MkQuery>>());
    });
  }

  test('a path value with a slash and no dot segment stays in one segment', () async {
    wire.next(MkAnswer.json(200, {'id': 'a/b', 'name': 'Lamp'}));
    expect(await getProduct(client, const IncomingProduct('a/b')), isA<treble.Ok<EndpointResponse>>());
    expect(wire.take().valueOrNull!.uri.path, '/v1/products/a%2Fb');
  });

  test('a failure of the wire is the Err of the call', () async {
    final offline = CadenceClient(
      api: treble.Api(base: Uri.parse('https://shop.test'), wire: const _FailingWire(treble.TimeoutFailure('slow'))),
    );
    final result = await getProduct(offline, const IncomingProduct('prd_1'));
    expect((result as treble.Err).failure, isA<treble.TimeoutFailure>());
  });

  test('refuses a CSV item that the server cannot read back, and sends nothing', () async {
    final result = await _search(client, const _Tags(['a,b', ' c']));

    expect((result as treble.Err).failure, isA<treble.InvalidRequestFailure>());
    expect(wire.take(), isA<treble.Err<MkQuery>>(), reason: 'the wire got no request');
    wire.next(MkAnswer(status: 204));
    expect(await _search(client, const _Tags(['a', 'b'])), isA<treble.Ok<EndpointResponse>>());
    expect(wire.take().valueOrNull!.uri.query, 'tags=a%2Cb');
  });

  test('reads a number and a boolean from the texts of a text-only codec', () async {
    final xml = CadenceClient(
      api: treble.Api(base: Uri.parse('https://shop.test/v1'), wire: wire),
      codecs: const [cadence.JsonCodec(), _MkTextCodec()],
      retry: const ClientRetry.none(),
    );
    const stock = Endpoint<IncomingProduct>.get(
      '/products/:id/stock',
      name: 'GetStock',
      incoming: IncomingProduct.contract,
      authentication: .none,
      responses: {200: ResponseSpec.of(_Stock.contract)},
    );
    wire.next(
      MkAnswer(
        status: 200,
        headers: treble.Headers.of({'content-type': 'application/xml'}),
        body: utf8.encode(jsonEncode({'count': 3, 'ok': true})),
      ),
    );

    final result = await stock(xml, const IncomingProduct('prd_1'));

    final answered = (result as treble.Ok<EndpointResponse>).value as Answered<Object?>;
    expect(((answered.body! as _Stock).count, (answered.body! as _Stock).ok), (3, true));
  });

  group('with no codec in the call, the body codec', () {
    late CadenceClient both;
    const desk = IncomingProduct('prd_1', name: 'Desk');

    setUp(() {
      both = CadenceClient(
        api: treble.Api(base: Uri.parse('https://shop.test/v1'), wire: wire),
        codecs: const [cadence.JsonCodec(), _MkCborCodec()],
        retry: const ClientRetry.none(),
      );
      wire.next(MkAnswer.json(200, {'id': 'prd_1', 'name': 'Desk'}));
    });

    test('is the first codec of the client that can encode a media type of the consumes of the endpoint', () async {
      await _putAs({'Application/CBOR'})(both, desk);
      final query = wire.take().valueOrNull!;
      expect((query.headers.first('content-type'), query.text.valueOrNull), ('application/cbor', 'cbor'));
    });

    test('is the first codec of the client that can encode, if the endpoint has no consumes', () async {
      await putProduct(both, desk);
      expect(wire.take().valueOrNull!.headers.first('content-type'), startsWith('application/json'));
    });

    test('is the codec of the call, if the call gives one', () async {
      await _putAs({'application/cbor'})(both, desk, codec: const cadence.JsonCodec());
      expect(wire.take().valueOrNull!.headers.first('content-type'), startsWith('application/json'));
    });

    test('is missing if no codec of the client can encode the consumes, and no request is sent', () async {
      final result = await _putAs({'application/x-www-form-urlencoded', 'text/plain'})(both, desk);
      final failure = (result as treble.Err<EndpointResponse>).failure;
      expect(
        failure.message,
        'The client has no codec that can encode a body of PutProduct as '
        'application/x-www-form-urlencoded, text/plain.',
      );
      expect(failure, isA<treble.InvalidRequestFailure>());
      expect(wire.take().valueOrNull, isNull);
    });
  });

  group('a multipart body', () {
    const desk = IncomingProduct('prd_1', name: 'Desk');

    setUp(() => wire.next(MkAnswer.json(200, {'id': 'prd_1', 'name': 'Desk'})));

    test('is sent if the endpoint consumes multipart/form-data and no codec of the client agrees', () async {
      await _putAs({'multipart/form-data'})(client, desk);
      final query = wire.take().valueOrNull!;
      expect(query.headers.first('content-type'), startsWith('multipart/form-data; boundary='));
      expect(query.text.valueOrNull, contains('content-disposition: form-data; name="name"\r\n\r\nDesk\r\n'));
    });

    test('is sent if the codec of the call is the multipart codec', () async {
      await putProduct(client, desk, codec: const cadence.MultipartCodec());
      expect(wire.take().valueOrNull!.headers.first('content-type'), startsWith('multipart/form-data; boundary='));
    });

    test('is not sent if a codec of the client can encode another media type of the consumes', () async {
      await _putAs({'multipart/form-data', 'application/json'})(client, desk);
      expect(wire.take().valueOrNull!.headers.first('content-type'), startsWith('application/json'));
    });
  });

  test('a malformed location gives no location, and the response is still read', () {
    final response = treble.DefaultResponse(status: 201, headers: treble.Headers.of({'location': 'http://[::1'}));
    expect(ResponseMeta.of(response, Uri.parse('https://shop.test/v1/products')).location, isNull);
  });

  test('an issue with a pointer that is not a text is at the root of its source', () {
    final issue = issueOfData(422, 'x', {'pointer': 5, 'source': 'body'});
    expect(issue.at, const IssuePath.from(.body));
  });

  test('pathOfPointer reads a pointer of a source outside the request', () {
    expect(pathOfPointer('/items/2', .resource).pointer, '/items/2');
    expect(pathOfPointer(null, null), IssuePath.root);
  });
}
