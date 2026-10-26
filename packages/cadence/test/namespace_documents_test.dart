import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule(maxLength: 8, pattern: '^n', patternName: 'note_id'));
  return r.build(() => id());
}

final class _Missing extends ActionHandler<String> {
  const _Missing();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => Reply.fail(NotFound('note', incoming));
}

final _api = [
  Route<Object?, Object?>.of(
    const Endpoint<String>.get(
      '/notes/:id',
      name: 'GetNote',
      incoming: RequestContract<String>(name: 'IncomingGetNote', read: _readId),
      authentication: Authentication.none,
      responses: {
        204: ResponseSpec.empty(),
        404: ResponseSpec.problem(issues: {NotFound.info}),
      },
    ),
    (_) => const _Missing(),
  ),
];

/// The codes of the problem responses of `GetNote` in [snapshot].
List<Object?> _problemCodes(Map<String, Object?> snapshot) => [
  for (final response in ((snapshot['GetNote']! as Map)['responses']! as Map).values)
    ...?(response as Map)['problem'] as List?,
];

void main() {
  test('the contract snapshot gives the documented codes in the namespace', () {
    expect(_problemCodes(contractSnapshotData(_api)), contains('cadence.not_found'));
    final codes = _problemCodes(contractSnapshotData(_api, namespace: 'shop'));
    expect(codes, contains('shop.not_found'));
    expect(codes, isNot(contains('cadence.not_found')));
  });

  test('the OpenAPI document names its extensions with the namespace', () {
    final standard = jsonEncode(openApiDocument(contractSnapshotData(_api), title: 'Notes', version: '1'));
    expect(standard, allOf(contains('"x-cadence"'), contains('"x-cadence-issues"')));
    final named = jsonEncode(
      openApiDocument(
        contractSnapshotData(_api, namespace: 'shop'),
        title: 'Notes',
        version: '1',
        namespace: 'shop',
      ),
    );
    expect(named, allOf(contains('"x-shop"'), contains('"x-shop-issues"'), contains('shop.not_found')));
    expect(named, isNot(contains('cadence')));
  });

  test('the schema writer puts the other constraints in its extension', () {
    const rule = TextRule(pattern: '^a', patternName: 'a_word');
    expect(
      JsonSchemaWriter(extension: 'x-shop').schema(rule.describe()),
      containsPair('x-shop', {'patternName': 'a_word'}),
    );
  });

  test('the dev tool routes have the path and the codes of the namespace', () {
    final store = RingBufferTraceStore();
    final standard = devToolRoutes(_api, traces: store);
    final named = devToolRoutes(_api, traces: store, namespace: 'shop');
    expect([for (final route in standard) route.endpoint.path], everyElement(startsWith('/_cadence/')));
    expect([for (final route in named) route.endpoint.path], everyElement(startsWith('/_shop/')));
    final given = devToolRoutes(_api, traces: store, namespace: 'shop', path: '/dev');
    expect([for (final route in given) route.endpoint.path], everyElement(startsWith('/dev/')));
  });
}
