import 'package:cadence_treble/cadence_treble.dart';
import 'package:test/test.dart';
import 'package:treble/mock.dart';
import 'package:treble/treble.dart' as treble;

import 'support/products.dart';

sealed class _Result {}

final class _Found extends _Result {
  _Found(this.product, this.etag);
  final OutgoingProduct product;
  final String etag;
}

final class _Pending extends _Result {}

final class _Problem extends _Result {
  _Problem(this.problem);
  final ProblemResponse problem;
}

void main() {
  late MkWire wire;
  late CadenceClient client;

  setUp(() {
    wire = MkWire();
    client = CadenceClient(
      api: treble.Api(base: Uri.parse('https://shop.test'), wire: wire),
      retry: const ClientRetry.none(),
    );
  });

  final typed = getProduct.typed<_Result>(
    on: {
      200: (body, meta) => meta.etag == null ? null : _Found(body! as OutgoingProduct, meta.etag!),
      202: (body, meta) => _Pending(),
    },
    problem: _Problem.new,
  );

  test('each documented status gives its typed value', () async {
    wire.next(
      MkAnswer.json(200, {'id': 'prd_1', 'name': 'Lamp'}).copyWith(
        headers: treble.Headers.of({'content-type': 'application/json', 'etag': '"v1"'}),
      ),
    );
    wire.next(MkAnswer(status: 202));
    final found = (await typed.call(client, const IncomingProduct('prd_1'))).valueOrNull! as _Found;
    expect((found.product.name, found.etag), ('Lamp', '"v1"'));
    expect((await typed.call(client, const IncomingProduct('prd_1'))).valueOrNull, isA<_Pending>());
    expect(typed.unmapped, isEmpty);
  });

  test('a problem goes to the problem function', () async {
    wire.next(
      MkAnswer.json(404, {
        'type': 'about:blank',
        'title': 'Not Found',
        'status': 404,
        'issues': [
          {'code': 'resource.not_found', 'message': 'No product.'},
        ],
      }).copyWith(headers: treble.Headers.of({'content-type': 'application/problem+json'})),
    );
    final result = (await typed.call(client, const IncomingProduct('prd_1'))).valueOrNull! as _Problem;
    expect(result.problem.status, 404);
  });

  test('a missing declared header and an unmapped status give UnexpectedResponse', () async {
    wire.next(MkAnswer.json(200, {'id': 'prd_1', 'name': 'Lamp'}));
    final missing = await typed.call(client, const IncomingProduct('prd_1'));
    expect((missing as treble.Err).failure, isA<UnexpectedResponse>().having((f) => f.status, 'status', 200));

    final partial = getProduct.typed<_Result>(on: {202: (_, _) => _Pending()}, problem: _Problem.new);
    expect(partial.unmapped, [200]);
    wire.next(MkAnswer.json(200, {'id': 'prd_1', 'name': 'Lamp'}));
    final unmapped = await partial.call(client, const IncomingProduct('prd_1'));
    expect((unmapped as treble.Err).failure, isA<UnexpectedResponse>());
  });

  test('a function that throws gives UnexpectedFailure', () async {
    final throwing = getProduct.typed<_Result>(
      on: {202: (_, _) => throw StateError('no')},
      problem: _Problem.new,
    );
    wire.next(MkAnswer(status: 202));
    final result = await throwing.call(client, const IncomingProduct('prd_1'));
    expect((result as treble.Err).failure, isA<treble.UnexpectedFailure>());
  });
}
