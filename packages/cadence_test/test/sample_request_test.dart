import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// A request to put a line in a cart, and the contracts of the tests.
final class SampleRequestTest {
  const SampleRequestTest(this.cart, this.sku, this.limit, this.tag, this.quantity);

  /// The line in the response.
  static const line = Contract<SampleRequestTest>(name: 'OutgoingLine', schema: ObjectRule(_line), toData: _data);

  /// The endpoint that reads each part of a request: the path, the query, a header and the body.
  static const putLine = Endpoint(
    name: 'PutLine',
    method: HttpMethod.post,
    path: '/carts/:cart/lines/:sku',
    incoming: RequestContract(name: 'IncomingPutLine', read: _read, body: .required),
    authentication: .none,
    idempotency: Idempotency.notApplicable(reason: 'a test of the samples'),
    responses: {200: ResponseSpec.of(line), 202: ResponseSpec.empty()},
  );

  final String cart;
  final String sku;
  final int limit;
  final String? tag;
  final int quantity;

  Map<String, Object?> toData() => {'cart': cart, 'sku': sku, 'limit': limit, 'tag': ?tag, 'quantity': quantity};
}

Checked<SampleRequestTest> _read(RequestReader r) {
  final cart = r.path('cart', const Uuid());
  final sku = r.path('sku', const TextRule(minLength: 3, maxLength: 8));
  final limit = r.queryOr('limit', const Integer(min: 1, max: 5), 1);
  final tag = r.header('x-tag', const TextRule(minLength: 1, maxLength: 10));
  final quantity = r.body(const ObjectRule(_quantity));
  return r.build(() => SampleRequestTest(cart.value, sku.value, limit.value, tag.value, quantity.value));
}

Checked<int> _quantity(ObjectReader f) {
  final quantity = f.required('quantity', const Integer(min: 1, max: 99));
  return f.build(() => quantity.value);
}

Checked<SampleRequestTest> _line(ObjectReader f) {
  final cart = f.required('cart', const Uuid());
  final sku = f.required('sku', const TextRule(minLength: 3, maxLength: 8));
  final limit = f.required('limit', const Integer(min: 1, max: 5));
  final tag = f.optional('tag', const TextRule(minLength: 1, maxLength: 10));
  final quantity = f.required('quantity', const Integer(min: 1, max: 99));
  return f.build(() => SampleRequestTest(cart.value, sku.value, limit.value, tag.value, quantity.value));
}

Map<String, Object?> _data(SampleRequestTest line) => line.toData();

Checked<String> _readCode(RequestReader r) {
  final code = r.path('code', const TextRule(pattern: r'^[A-Z]{3}$', patternName: 'code'));
  return r.build(() => code.value);
}

/// Gives the line that it reads.
final class _PutLineHandler extends ActionHandler<SampleRequestTest> {
  const _PutLineHandler();

  @override
  Future<Reply> handle(SampleRequestTest incoming, RequestContext ctx) async =>
      Reply.ok(SampleRequestTest.line.of(incoming));
}

void main() {
  final MkApp<String> app = MkApp(
    routes: [Route<SampleRequestTest, String>.of(SampleRequestTest.putLine, (_) => const _PutLineHandler())],
    dependencies: 'deps',
    work: const UnitOfWork.none(reason: 'a test of the samples'),
  );

  test('a sample request passes the contract of the endpoint, and the handler gets it', () async {
    for (var seed = 0; seed < 30; seed++) {
      final request = MkRequest.sample(SampleRequestTest.putLine, seed: seed).valueOrNull!;
      final response = await app.send(request);
      expect(response, hasStatus(200), reason: 'seed $seed: ${request.uri}');
      expect(response, hasContract(SampleRequestTest.line, isA<SampleRequestTest>()));
    }
  });

  test('a seed gives the same request, and other seeds give other requests', () {
    String uriOf(int seed) => MkRequest.sample(SampleRequestTest.putLine, seed: seed).valueOrNull?.uri.toString() ?? '';
    expect(uriOf(3), uriOf(3));
    expect({for (var seed = 0; seed < 10; seed++) uriOf(seed)}, hasLength(greaterThan(1)));
  });

  test('a rule that the sampler does not know gives NoSample at the path of the parameter', () {
    const endpoint = Endpoint(
      name: 'FindCode',
      method: HttpMethod.get,
      path: '/codes/:code',
      incoming: RequestContract(name: 'IncomingFindCode', read: _readCode),
      authentication: .none,
      responses: {204: ResponseSpec.empty()},
    );
    expect(
      MkRequest.sample(endpoint),
      isA<Fail<MkRequest>>().having((fail) => fail.issues.firstOrNull?.at.pointer, 'pointer', '/path/code'),
    );
  });

  test('sampleOutgoing gives a value of the contract of a status', () {
    final value = sampleOutgoing(SampleRequestTest.putLine, seed: 2).valueOrNull;
    expect(value, isA<SampleRequestTest>());
    expect(sampleOutgoing(SampleRequestTest.putLine, seed: 2).valueOrNull?.toString(), value?.toString());
  });

  test('sampleOutgoing gives NoSample for a status with no response, or a response with no body', () {
    String reasonOf(int status) => switch (sampleOutgoing(SampleRequestTest.putLine, status: status)) {
      Fail(:final issues) => '${issues.firstOrNull?.kind.params['reason'] ?? ''}',
      Pass() => 'a Pass',
    };
    expect(reasonOf(404), 'the endpoint documents no response with the status 404');
    expect(reasonOf(202), 'the endpoint has no body for 202');
  });
}
