import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<String> _readId(RequestReader r) {
  final id = r.path('productId', const TextRule());
  return r.build(() => id.value);
}

const _getProduct = Endpoint<String>.get(
  '/products/:productId',
  name: 'GetProduct',
  incoming: RequestContract<String>(name: 'IncomingGetProduct', read: _readId),
  authentication: .none,
  responses: {204: ResponseSpec.empty()},
);

/// Writes one line with the id of the product, and one line with a field that has the name of a request field.
final class _Logs extends ActionHandler<String> {
  const _Logs();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    ctx.logger.info('product.read', fields: {'productId': incoming});
    ctx.logger.warn('product.odd', fields: {'path': '/other'});
    return const Reply.noContent();
  }
}

/// The app, and the lines of its log as maps.
(App<String, String>, List<Map<String, Object?>>) _app() {
  final lines = <Map<String, Object?>>[];
  final app = App.build<String, String>(
    routes: [Route<String, String>.of(_getProduct, (_) => const _Logs())],
    root: 'root',
    observability: Observability(
      logs: LogPolicy.json(write: (line) => lines.add(jsonDecode(line) as Map<String, Object?>)),
    ),
  ).valueOrNull!;
  return (app, lines);
}

RawRequest _get(String path) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse(path),
  headers: const Headers.empty(),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_7'), source: 'test', traceId: 'trace_7'),
);

/// The line `product.read` of a request to `/products/prd_1`, with its fields in sequence.
final readLine = {
  'time': matches(RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$')),
  'level': 'info',
  'message': 'product.read',
  'requestId': 'req_7',
  'traceId': 'trace_7',
  'method': 'GET',
  'path': '/products/prd_1',
  'routeTemplate': '/products/:productId',
  'endpoint': 'GetProduct',
  'version': '1',
  'productId': 'prd_1',
};

void main() {
  group('a line of ctx.logger', () {
    late Map<String, Object?> line;
    setUp(() async {
      final (app, lines) = _app();
      await app.handle(_get('/products/prd_1?include=images'));
      line = lines.firstWhere((line) => line['message'] == 'product.read');
    });

    test('has the fields of the request, then the fields of the line', () {
      expect(line.keys, readLine.keys);
    });

    test('has the values of the request and of the line', () {
      expect(line, readLine);
    });
  });

  test('a field of a line cannot replace a request field', () async {
    final (app, lines) = _app();
    await app.handle(_get('/products/prd_1'));
    final line = lines.firstWhere((line) => line['message'] == 'product.odd');
    expect(line, containsPair('path', '/products/prd_1'));
    expect(line, containsPair('fields.path', '/other'));
  });

  test('the summary line has the same request fields as the lines of the handler', () async {
    final (app, lines) = _app();
    await app.handle(_get('/products/prd_1'));
    final summary = lines.last;
    expect(summary['message'], '204 at to_content');
    const keys = ['requestId', 'traceId', 'method', 'path', 'routeTemplate', 'endpoint'];
    expect(keys.map((key) => summary[key]), keys.map((key) => lines.first[key]));
  });

  test('a context with no logger drops each line', () {
    final logger = RequestContext(requestId: const RequestId('req_1'), endpoint: _getProduct).logger;
    expect(() => logger.info('product.read'), returnsNormally);
  });
}
