import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule(minLength: 2));
  return r.build(() => id());
}

const _incoming = RequestContract<String>(name: 'IncomingId', read: _readId);

final class _Empty extends ActionHandler<String> {
  const _Empty();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => const Reply.noContent();
}

Route<Object?, Object?> _route(String name, String path) => Route<Object?, Object?>.of(
  Endpoint<String>.get(
    path,
    name: name,
    incoming: _incoming,
    authentication: Authentication.none,
    responses: const {204: ResponseSpec.empty()},
  ),
  (_) => const _Empty(),
);

void main() {
  test('gives each endpoint of the version by name, in the sequence of the names, as JSON values', () {
    final data = contractSnapshotData([_route('GetOrder', '/orders/:id'), _route('GetCart', '/carts/:id')]);
    expect(data.keys, ['GetCart', 'GetOrder']);
    final order = data['GetOrder']! as Map<String, Object?>;
    expect((order['method'], order['path']), ('GET', '/orders/:id'));
    expect(order['responses'], {'204': <String, Object?>{}});
    expect(order['incoming'], isA<Map<String, Object?>>());
    expect(data, isNot(contains(contractEventsKey)));
  });

  test('gives the OpenAPI document of the running app from the same Data as the CLI', () {
    final data = contractSnapshotData([_route('GetOrder', '/orders/:id')]);
    final document = openApiDocument(data, title: 'shop', version: '1');
    expect((document['paths']! as Map).keys, ['/orders/{id}']);
  });
}
