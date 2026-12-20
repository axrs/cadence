import 'dart:io';

import 'package:cadence_contract_gen/builder.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:test/test.dart';
import 'package:treble/mock.dart';
import 'package:treble/treble.dart' as treble;

import 'fixtures/client_endpoints.dart';
import 'fixtures/client_endpoints.responses.g.dart';
import 'support/resolve.dart';

/// Gives a text for the [issue]. The switch has a case for each kind that the endpoint declares.
String _describe(RenameProductIssue issue) => switch (issue) {
  RenameProductSkuTaken(:final kind, :final issue) => '${kind.sku} at ${issue.pointer}',
  RenameProductStockTooLow(:final kind) => '${kind.available} left',
  RenameProductCatalogFrozen() => 'frozen',
  RenameProductNotFound(:final kind) => 'no ${kind.resource}',
  RenameProductOtherIssue(:final issue) => 'other ${issue.kind.runtimeType}',
};

void main() {
  test('the library of client results is the same as the output of the generator', () async {
    final generated = generateClientResponses(
      await resolveLibrary('test/fixtures/client_endpoints.dart'),
      source: 'client_endpoints.dart',
    );
    expect(generated.errors, isEmpty);
    expect(
      generated.source,
      File('test/fixtures/client_endpoints.responses.g.dart').readAsStringSync().replaceAll('\r\n', '\n'),
      reason: 'Run `dart run build_runner build` in cadence_contract_gen.',
    );
  });

  test('the generator collects each problem in the endpoints, and writes no source', () async {
    final generated = generateClientResponses(
      await resolveLibrary('test/invalid/invalid_endpoints.dart'),
      source: 'invalid_endpoints.dart',
    );
    expect(generated.source, isNull);
    expect(generated.errors, [
      'badName: the name "get-a" of the endpoint is not a Dart class name.',
      'badStatuses: the name "Same" of the status 204 is used two times.',
      'badStatuses: the header "meta" of the status 206 gives no usable field name.',
      'badIssues: the name "GetCNotFound" of an issue class is used two times.',
    ]);
  });

  test('a library with no endpoint gives no source', () async {
    final generated = generateClientResponses(
      await resolveLibrary('test/fixtures/flat_contracts.dart'),
      source: 'flat_contracts.dart',
    );
    expect(generated.source, isNull);
    expect(generated.errors, isEmpty);
  });

  group('the typed calls', () {
    late MkWire wire;
    late CadenceClient client;

    setUp(() {
      wire = MkWire();
      client = CadenceClient(
        api: treble.Api(base: Uri.parse('https://shop.test'), wire: wire),
        retry: const ClientRetry.none(),
      );
    });

    MkAnswer product(int status, Map<String, String> headers) => MkAnswer.json(status, {
      'id': 'prd_2',
      'name': 'Lamp',
    }).copyWith(headers: treble.Headers.of({'content-type': 'application/json', ...headers}));

    test('each status gives its class, with the body and the declared headers', () async {
      wire
        ..next(product(200, {'etag': '"v1"'}))
        ..next(MkAnswer(status: 304));
      final found = (await getProductTyped(client, const IncomingProductId('prd_2'))).valueOrNull;
      final GetProduct200(:body, :etag) = found! as GetProduct200;
      expect((body.name, etag), ('Lamp', '"v1"'));
      final same = (await getProductTyped(client, const IncomingProductId('prd_2'))).valueOrNull;
      expect(same, isA<ProductNotModified>());

      wire
        ..next(product(201, {'location': '/products/prd_2', 'x-copy-count': '3'}))
        ..next(MkAnswer(status: 202));
      final copied = (await copyProductTyped(client, const IncomingProductId('prd_1'))).valueOrNull! as ProductCopied;
      expect((copied.location, copied.xCopyCount), (Uri.parse('https://shop.test/products/prd_2'), '3'));
      expect((await copyProductTyped(client, const IncomingProductId('prd_1'))).valueOrNull, isA<CopyPending>());
      expect([...getProductTyped.unmapped, ...copyProductTyped.unmapped], isEmpty);
    });

    test('a problem gives the problem class, and a missing header gives UnexpectedResponse', () async {
      wire
        ..next(
          MkAnswer.json(404, {
            'type': 'about:blank',
            'title': 'Not Found',
            'status': 404,
            'issues': [
              {'code': 'resource.not_found', 'message': 'No product.'},
            ],
          }).copyWith(headers: treble.Headers.of({'content-type': 'application/problem+json'})),
        )
        ..next(product(201, {'location': '/products/prd_2'}));
      final problem = (await getProductTyped(client, const IncomingProductId('prd_9'))).valueOrNull;
      expect((problem! as GetProductProblem).problem.status, 404);
      final missing = await copyProductTyped(client, const IncomingProductId('prd_1'));
      expect((missing as treble.Err).failure, isA<UnexpectedResponse>());
    });

    test('each issue of a problem gives the class of its declared kind, with no catalog on the client', () async {
      wire.next(
        MkAnswer.json(409, {
          'issues': [
            {
              'code': 'shop.sku_taken',
              'source': 'body',
              'pointer': '/body/sku',
              'params': {'sku': 'A-1'},
            },
            {'code': 'shop.catalog_frozen'},
            {
              'code': 'cadence.not_found',
              'params': {'resource': 'product'},
            },
            {'code': 'shop.stock_too_low', 'params': <String, Object?>{}},
            {'code': 'shop.supplier_inactive'},
            {'code': 'cadence.required'},
          ],
        }).copyWith(headers: treble.Headers.of({'content-type': 'application/problem+json'})),
      );
      final problem = (await renameProductTyped(client, const IncomingProductId('prd_1'))).valueOrNull!;
      expect((problem as RenameProductProblem).issues.map(_describe), [
        'A-1 at /body/sku',
        'frozen',
        'no product',
        // The params are not correct, so the kind is not known.
        'other UnknownIssue',
        // The kind has no `fromParams`.
        'other UnknownIssue',
        'other Required',
      ]);
    });
  });
}
