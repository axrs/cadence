/// Tests the log lines of the shop: the events of the handlers and the line of each request.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_service/shop_service.dart';
import 'package:test/test.dart';

import 'create_product_test.dart' show aBody;
import 'support/a_product.dart';
import 'support/shop_app.dart';

void main() {
  test('GetProduct writes product.read, with the fields of the request', () async {
    final app = shopApp(dependencies: ShopDeps.fake(products: InMemoryProductStore.on({})..put(aProduct())));
    await app.send(MkRequest.get('/products/prd_1'));
    expect(
      app.logs,
      contains(
        hasLog(
          level: LogLevel.info,
          message: 'product.read',
          fields: {
            'productId': 'prd_1',
            'requestId': isA<String>(),
            'method': 'GET',
            'path': '/products/prd_1',
            'routeTemplate': '/products/:productId',
            'endpoint': 'GetProduct',
          },
        ),
      ),
    );
  });

  test('CreateProduct writes product.created with the id and the status', () async {
    final app = shopApp();
    await app.send(MkRequest.post('/products', data: aBody()));
    expect(
      app.logs,
      contains(hasLog(message: 'product.created', fields: {'status': 'draft', 'method': 'POST'})),
    );
  });

  test('the line of GetProduct has the method, the path, the request id and the time in each format', () async {
    final lines = {for (final format in LogFormat.values) format: <String>[]};
    final root = (await localRoot()).valueOrNull!;
    final app = buildShopApp(
      root,
      auth: staffAuthenticator(),
      observability: Observability(
        logs: LogPolicy(
          outputs: [for (final format in LogFormat.values) LogOutput(write: lines[format]!.add, format: format)],
          summary: false,
        ),
      ),
    ).valueOrNull!;
    final request = MkRequest.get('/products/prd_1').toRaw(codecs: app.codecs, requestId: 'req_7').valueOrNull!;
    await app.handle(request);
    final time = RegExp(r'\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z');
    expect(
      lines[LogFormat.jsonl]!.single,
      allOf(
        contains('"message":"product.read"'),
        contains('"requestId":"req_7"'),
        contains('"method":"GET"'),
        contains('"path":"/products/prd_1"'),
        contains('"productId":"prd_1"'),
        matches(time),
      ),
    );
    expect(
      lines[LogFormat.text]!.single,
      matches(RegExp('^${time.pattern} INFO  req_7 GET /products/prd_1 product.read productId=prd_1\$')),
    );
    expect(
      lines[LogFormat.logfmt]!.single,
      allOf(
        matches(RegExp('^time=${time.pattern} level=info message=product.read requestId=req_7 ')),
        contains(' method=GET path=/products/prd_1 '),
        endsWith(' productId=prd_1'),
      ),
    );
  });
}
