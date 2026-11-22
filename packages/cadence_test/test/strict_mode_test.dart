import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/products_app.dart' show Product;

final class Gone extends DomainIssue {
  const Gone();

  static const info = IssueInfo<Gone>('shop.gone', status: 410);

  @override
  IssueInfo<Gone> get descriptor => info;

  @override
  Map<String, Object?> get params => const {};
}

final class Unknown {
  const Unknown();
}

Checked<String> readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

/// The id of the request decides the reply.
final class StrictHandler extends ActionHandler<String> {
  StrictHandler(Object? _);

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (incoming) {
    'ok' => Reply.ok(Product.contract.of(const Product('prd_1', 'Lamp'))),
    'created' => Reply.created(Product.contract.of(const Product('prd_1', 'Lamp')), location: Uri.parse('/p')),
    'gone' => Reply.fail(const Gone()),
    'missing' => Reply.fail(const NotFound('item', 'missing')),
    'unprocessable' => Reply.reject(Issues.single(const Gone()), status: 422),
    'throws' => throw StateError('broken'),
    'bad' => Reply.ok(Product.contract.of(const Product('bad', 'Lamp'))),
    'effect' => () {
      ctx.effects.record(const Unknown());
      return const Reply.noContent();
    }(),
    _ => const Reply.noContent(),
  };
}

Route<Object?, Object?> route({Set<IssueInfo> issues = const {Gone.info}, Map<int, ResponseSpec>? responses}) =>
    Route.of(
      Endpoint<String>(
        name: 'GetItem',
        method: HttpMethod.get,
        path: '/items/:id',
        incoming: const RequestContract<String>(name: 'IncomingGetItem', read: readId),
        authentication: .none,
        responses: responses ?? const {200: ResponseSpec.of(Product.contract), 204: ResponseSpec.empty()},
        issues: issues,
      ),
      StrictHandler.new,
    );

MkApp<Object?> mkApp({
  Route<Object?, Object?>? with_,
  bool strict = true,
  OutgoingPolicy outgoing = .fail,
}) => MkApp<Object?>(
  routes: [with_ ?? route()],
  dependencies: null,
  work: const UnitOfWork.none(reason: 'a test of strict mode'),
  outgoing: outgoing,
  strict: strict,
);

/// The message of the failure of [body], or `null` if the test did not fail.
Future<String?> failure(Future<void> Function() body) async {
  try {
    await body();
    return null;
  } on TestFailure catch (failure) {
    return failure.message ?? '';
  }
}

void main() {
  group('strict mode passes', () {
    test('a documented status and a declared issue', () async {
      final app = mkApp();
      expect(await app.send(MkRequest.get('/items/ok')), hasStatus(200));
      expect(await app.send(MkRequest.get('/items/none')), hasStatus(204));
      expect(await app.send(MkRequest.get('/items/gone')), hasStatus(410));
    });

    test('a response with no endpoint: no route, a wrong method, OPTIONS', () async {
      final app = mkApp();
      expect(await app.send(MkRequest.get('/missing')), hasStatus(404));
      expect(await app.send(MkRequest(HttpMethod.delete, '/items/ok')), hasStatus(405));
      expect(await app.send(MkRequest(HttpMethod.options, '/items/ok')), hasStatus(204));
    });

    test('an issue at another status, with a ResponseSpec.problem for it', () async {
      final app = mkApp(
        with_: route(
          responses: const {
            200: ResponseSpec.of(Product.contract),
            422: ResponseSpec.problem(issues: {Gone.info}),
          },
        ),
      );
      expect(await app.send(MkRequest.get('/items/unprocessable')), hasStatus(422));
    });
  });

  group('strict mode fails the test', () {
    test('for a status that the endpoint does not document', () async {
      final message = await failure(() => mkApp().send(MkRequest.get('/items/created')));
      expect(message, contains('Strict mode: MkRequest(GET /items/created) gave 201, and 1 problem(s):'));
      expect(message, contains('the status 201 is not documented: add 201: ResponseSpec… to GetItem.responses'));
    });

    test('for an issue that the endpoint does not declare, with the line to add', () async {
      final message = await failure(() => mkApp().send(MkRequest.get('/items/missing')));
      expect(
        message,
        contains('the issue cadence.not_found (404) is not documented: add NotFound.info to GetItem.issues'),
      );
    });

    test('with the code of the namespace of the app', () async {
      final app = MkApp<Object?>(
        routes: [route()],
        dependencies: null,
        work: const UnitOfWork.none(reason: 'a test of strict mode'),
        namespace: 'shop',
      );
      final message = await failure(() => app.send(MkRequest.get('/items/missing')));
      expect(message, contains('the issue shop.not_found (404) is not documented'));
    });

    test('for an issue at a status other than its own, with the ResponseSpec.problem to add', () async {
      final message = await failure(() => mkApp().send(MkRequest.get('/items/unprocessable')));
      expect(
        message,
        contains('add 422: ResponseSpec.problem(issues: {Gone.info}) to GetItem.responses'),
      );
    });

    test('for the safety net, with the type of the exception', () async {
      final message = await failure(() => mkApp().send(MkRequest.get('/items/throws')));
      expect(message, contains('the internal issue cadence.unexpected'));
      expect(message, contains('the safety net caught a StateError'));
      expect(message, contains('  The exception: Bad state: broken\n    #0 '));
      expect(message, contains('strict_mode_test.dart'));
    });

    test('for an outgoing contract violation, also if the app sends with logAndSend', () async {
      final app = mkApp(outgoing: .logAndSend);
      final message = await failure(() => app.send(MkRequest.get('/items/bad')));
      expect(message, contains('the internal issue cadence.contract_violation'));
      expect(message, contains('the response does not agree with Product'));
    });

    test('for an effect with no route', () async {
      final message = await failure(() => mkApp().send(MkRequest.get('/items/effect')));
      expect(message, contains('the internal issue cadence.unregistered_effect'));
      expect(
        message,
        contains('(Unknown has no route: add an `EffectRoute` for Unknown to `EffectHandling(registry:)`)'),
      );
    });
  });

  group('with strict: false', () {
    test('no check fails the test', () async {
      final app = mkApp(strict: false);
      expect(await app.send(MkRequest.get('/items/created')), hasStatus(201));
      expect(await app.send(MkRequest.get('/items/missing')), hasStatus(404));
      expect(await app.send(MkRequest.get('/items/throws')), hasStatus(500));
    });

    test('the outgoing policy of the app stays', () async {
      final app = mkApp(strict: false, outgoing: .logAndSend);
      expect(await app.send(MkRequest.get('/items/bad')), hasStatus(200));
      expect(app.strict, isFalse);
    });
  });
}
