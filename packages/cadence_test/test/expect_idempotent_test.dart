import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

Checked<int> _readAmount(RequestReader r) {
  final body = r.body(const ObjectRule(_amount));
  return r.build(() => body.value);
}

Checked<int> _amount(ObjectReader f) {
  final amount = f.required('amount', const Integer(min: 1));
  return f.build(() => amount.value);
}

Object? _same(int amount) => amount;

const _refund = Contract<int>(name: 'OutgoingRefund', schema: Integer(min: 1), toData: _same);

const _createRefund = Endpoint<int>(
  name: 'CreateRefund',
  method: HttpMethod.post,
  path: '/refunds',
  incoming: RequestContract<int>(name: 'IncomingRefund', read: _readAmount, body: .required),
  authentication: .required,
  idempotency: Idempotency.required(),
  responses: {
    201: ResponseSpec.of(_refund, headers: {'location'}),
  },
  issues: {NotFound.info},
);

/// Gives `201` with the amount. The amount `13` is `404`.
final class _RefundHandler extends ActionHandler<int> {
  _RefundHandler(this.calls);

  final List<int> calls;

  @override
  Future<Reply> handle(int incoming, RequestContext ctx) async {
    calls.add(incoming);
    if (incoming == 13) return Reply.fail(const NotFound('order', 'ord_13'));
    return Reply.created(_refund.of(incoming), location: Uri.parse('/refunds/$incoming'));
  }
}

/// A broken store: each claim is `Fresh`, so a retry runs the handler again.
final class _AlwaysFresh implements IdempotencyStore {
  @override
  Future<Checked<IdempotencyClaim>> claim(
    IdempotencyScopedKey key,
    String fingerprint, {
    required Duration lease,
  }) async => const Pass(Fresh());

  @override
  Future<Checked<void>> complete(
    IdempotencyScopedKey key,
    StoredResponse response, {
    required Duration retention,
  }) async => Checked.ok;

  @override
  Future<Checked<void>> release(IdempotencyScopedKey key) async => Checked.ok;
}

MkRequest _refundOf(int amount) => MkRequest.post('/refunds', data: {'amount': amount});

void main() {
  late List<int> calls;

  setUp(() => calls = []);

  MkApp<String> app({IdempotencyStore? store, String namespace = Problem.defaultNamespace}) => MkApp<String>(
    routes: [Route<int, String>.of(_createRefund, (_) => _RefundHandler(calls))],
    dependencies: 'deps',
    namespace: namespace,
    authenticator: MkAuthenticator<String>.as('usr_1', subject: 'usr_1'),
    idempotency: IdempotencyKeys(store: store == null ? null : (_) => store),
  );

  test('passes for an endpoint that keeps the contract, and the handler runs once for each new key', () async {
    await expectIdempotent(app(), _createRefund, request: _refundOf(5), mutated: _refundOf(6), failing: _refundOf(13));
    // Step 1, one request of step 5, the failure of step 6 and its retry.
    expect(calls, [5, 5, 13, 5]);
  });

  test('passes for an app with its own namespace', () async {
    await expectIdempotent(
      app(namespace: 'shop'),
      _createRefund,
      request: _refundOf(5),
      mutated: _refundOf(6),
      failing: _refundOf(13),
    );
  });

  test('one app passes many checks: each check uses new keys', () async {
    final shared = app();
    for (var i = 0; i < 3; i++) {
      await expectIdempotent(
        shared,
        _createRefund,
        request: _refundOf(5),
        mutated: _refundOf(6),
        failing: _refundOf(13),
      );
    }
    calls.clear();
    await expectIdempotent(shared, _createRefund, request: _refundOf(7), mutated: _refundOf(8));
    expect(calls.first, 7, reason: 'the handler runs for the first request of the fourth check');
  });

  test('fails for a store that does not replay, and names the step', () async {
    await expectLater(
      expectIdempotent(
        app(store: _AlwaysFresh()),
        _createRefund,
        request: _refundOf(5),
        mutated: _refundOf(6),
      ),
      throwsA(isA<TestFailure>().having((e) => e.message, 'message', contains('step 2'))),
    );
  });

  test('fails for an endpoint with no keys', () async {
    const plain = Endpoint<int>(
      name: 'Plain',
      method: HttpMethod.post,
      path: '/plain',
      incoming: RequestContract<int>(name: 'IncomingRefund', read: _readAmount, body: .required),
      authentication: .required,
      idempotency: Idempotency.notApplicable(reason: 'a test'),
      responses: {201: ResponseSpec.of(_refund)},
    );
    await expectLater(
      expectIdempotent(app(), plain, request: _refundOf(5), mutated: _refundOf(6)),
      throwsA(isA<TestFailure>().having((e) => e.message, 'message', contains('does not use idempotency keys'))),
    );
  });
}
