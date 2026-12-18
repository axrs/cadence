import 'dart:convert';
import 'dart:math';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:test/test.dart';
import 'package:treble/mock.dart';
import 'package:treble/treble.dart' as treble;

import 'support/products.dart';

/// `POST /products`, with an idempotency key.
const _createProduct = Endpoint<IncomingProduct>.post(
  '/products',
  name: 'CreateProduct',
  incoming: IncomingProduct.contract,
  authentication: .none,
  responses: {201: ResponseSpec.of(OutgoingProduct.contract)},
  idempotency: Idempotency.required(),
);

/// `POST /products/:id/archive`, with no idempotency key.
const _archive = Endpoint<IncomingProduct>.post(
  '/products/:id/archive',
  name: 'ArchiveProduct',
  incoming: IncomingProduct.contract,
  authentication: .none,
  responses: {200: ResponseSpec.of(OutgoingProduct.contract)},
  idempotency: Idempotency.notApplicable(reason: 'test'),
);

MkAnswer _problem(int status, String code, {Map<String, Object?> params = const {}, String? retryAfter}) => MkAnswer(
  status: status,
  headers: treble.Headers.of({'content-type': 'application/problem+json', 'retry-after': ?retryAfter}),
  body: utf8.encode(
    jsonEncode({
      'status': status,
      'issues': [
        {'code': code, 'source': 'resource', 'params': params},
      ],
    }),
  ),
);

/// A wire that gives a timeout for the first request, then sends to [next].
final class _TimeoutOnce implements treble.Wire {
  _TimeoutOnce(this.next);
  final treble.Wire next;
  final keys = <String?>[];

  @override
  Future<treble.Result<treble.Response>> send(treble.Request request) async {
    keys.add(request.headers.first('idempotency-key'));
    if (keys.length == 1) return const treble.Err(treble.TimeoutFailure('slow'));
    return next.send(request);
  }
}

void main() {
  late MkWire wire;
  late List<Duration> waits;

  CadenceClient client({treble.Wire? through, Future<bool> Function()? onUnauthorized}) => CadenceClient(
    api: treble.Api(base: Uri.parse('https://shop.test'), wire: through ?? wire),
    retry: ClientRetry.standard(pause: (wait) async => waits.add(wait)),
    onUnauthorized: onUnauthorized,
  );

  setUp(() {
    wire = MkWire();
    waits = [];
  });

  group('Backoff.exponential from 1 second to 30 seconds', () {
    const backoff = Backoff.exponential(first: Duration(seconds: 1), max: Duration(seconds: 30));

    for (final (attempt, seconds) in [(1, 1), (2, 2), (3, 4), (5, 16), (6, 30)]) {
      test('waits $seconds seconds after the attempt $attempt', () {
        expect(backoff.after(attempt), Duration(seconds: seconds));
      });
    }

    for (final attempt in [44, 45, 64, 1000, 1 << 40]) {
      test('waits the maximum after the attempt $attempt, with no overflow', () {
        expect(backoff.after(attempt), const Duration(seconds: 30));
      });
    }
  });

  test('a backoff of zero stays zero after a large attempt', () {
    expect(const Backoff.exponential(first: .zero).after(1 << 40), Duration.zero);
  });

  test('IdempotencyKey.generate gives a new UUID of version 4 each time', () {
    final key = IdempotencyKey.generate(random: Random(1));
    expect(key.value, matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
    expect(IdempotencyKey.generate(), isNot(IdempotencyKey.generate()));
  });

  test('a call to an idempotent endpoint makes one key and keeps it after a timeout', () async {
    final timeoutOnce = _TimeoutOnce(wire);
    wire.next(MkAnswer.json(201, {'id': 'prd_1', 'name': 'Lamp'}));
    final result = await _createProduct(
      client(through: timeoutOnce),
      const IncomingProduct('prd_1', name: 'Lamp'),
    );
    expect(result.valueOrNull, isA<Answered<Object?>>());
    final [first, second] = timeoutOnce.keys;
    expect(first, isNotNull);
    expect(second, first);
    expect(waits, [const Duration(milliseconds: 200)]);
  });

  test('a key from the caller goes in the header, and 503 and 409 in progress are sent again with it', () async {
    wire
      ..next(_problem(503, 'cadence.unavailable', retryAfter: '2'))
      ..next(_problem(409, 'cadence.idempotency_in_progress'))
      ..next(MkAnswer.json(201, {'id': 'prd_1', 'name': 'Lamp'}));
    final result = await _createProduct(
      client(),
      const IncomingProduct('prd_1', name: 'Lamp'),
      idempotencyKey: 'key-0123456789abcdef',
    );
    expect(result.valueOrNull, isA<Answered<Object?>>());
    final keys = wire.takeAll(answer: anything).valueOrNull!.map((query) => query.headers.first('idempotency-key'));
    expect(keys, List.filled(3, 'key-0123456789abcdef'));
    expect(waits, [const Duration(seconds: 2), const Duration(milliseconds: 400)]);
  });

  test('a POST with no key is not sent again', () async {
    wire.next(_problem(503, 'cadence.unavailable'));
    final unsafe = await _archive(client(), const IncomingProduct('prd_1'));
    expect((unsafe.valueOrNull! as ProblemResponse).status, 503);
    expect(wire.queries, 1);
    expect(waits, isEmpty);
  });

  test('a 4xx is not sent again', () async {
    wire.next(_problem(404, 'cadence.not_found', params: {'resource': 'product'}));
    final notFound = await getProduct(client(), const IncomingProduct('prd_1'));
    final problem = notFound.valueOrNull! as ProblemResponse;
    expect(problem.issues.firstOf<NotFound>()?.resource, 'product');
    expect(wire.queries, 1);
    expect(waits, isEmpty);
  });

  for (final seconds in ['18446744073709', '99999999999999999999']) {
    test('a 503 with a retry-after of $seconds seconds goes back to the caller, with a wait of one year', () async {
      wire.next(_problem(503, 'cadence.unavailable', retryAfter: seconds));
      final result = await getProduct(client(), const IncomingProduct('prd_1'));
      expect((result.valueOrNull! as ProblemResponse).meta.retryAfter, const Duration(days: 365));
      expect(waits, isEmpty);
    });
  }

  test('a 429 waits for a short retry-after; a long retry-after goes back to the caller', () async {
    wire
      ..next(_problem(429, 'cadence.rate_limited', retryAfter: '1'))
      ..next(_problem(429, 'cadence.rate_limited', retryAfter: '60'));
    final result = await getProduct(client(), const IncomingProduct('prd_1'));
    expect((result.valueOrNull! as ProblemResponse).meta.retryAfter, const Duration(seconds: 60));
    expect(waits, [const Duration(seconds: 1)]);
  });

  test('the client stops after the maximum attempts', () async {
    wire.next(_problem(502, 'cadence.upstream_failed', params: {'service': 'db'}), count: 5);
    final result = await getProduct(client(), const IncomingProduct('prd_1'));
    expect((result.valueOrNull! as ProblemResponse).issues.firstOf<UpstreamFailed>()?.service, 'db');
    expect(wire.queries, 3);
  });

  test('after a 401, onUnauthorized runs one time, and the request goes again if it gives true', () async {
    var refreshes = 0;
    wire
      ..next(_problem(401, 'cadence.authentication_required'))
      ..next(MkAnswer.json(200, {'id': 'prd_1', 'name': 'Lamp'}))
      ..next(_problem(401, 'cadence.authentication_required'), count: 2);
    final refreshed = client(onUnauthorized: () async => ++refreshes > 0);
    expect((await getProduct(refreshed, const IncomingProduct('prd_1'))).valueOrNull, isA<Answered<Object?>>());
    final still = await getProduct(refreshed, const IncomingProduct('prd_1'));
    expect((still.valueOrNull! as ProblemResponse).issues.has<AuthenticationRequired>(), isTrue);
    expect(refreshes, 2);
    final refused = client(onUnauthorized: () async => false);
    wire.next(_problem(401, 'cadence.authentication_required'));
    expect((await getProduct(refused, const IncomingProduct('prd_1'))).valueOrNull, isA<ProblemResponse>());
  });
}
