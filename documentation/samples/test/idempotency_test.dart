import 'package:cadence_doc_samples/guides/idempotency.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

// #docregion test
void main() {
  late BankDeps deps;
  late MkApp<BankDeps> app;

  setUp(() {
    deps = (transfers: <Transfer>[]);
    app = MkApp(
      routes: bankRoutes,
      dependencies: deps,
      authenticator: MkAuthenticator.as('usr_ana'),
      work: FakeUnitOfWork(),
    );
  });

  MkRequest transfer(int amountCents) =>
      MkRequest.post('/transfers', data: {'to': 'acc_2', 'amountCents': amountCents});

  test('CreateTransfer follows each rule of idempotency keys', () async {
    await expectIdempotent(app, createTransfer, request: transfer(5000), mutated: transfer(9000));
  });

  test('a retry gets the first response, and the bank makes one transfer', () async {
    const key = '0f6c3a5e-7d1b-4c2a-9e8f-1a2b3c4d5e6f';
    final first = await app.send(transfer(5000).idempotencyKey(key));
    final again = await app.send(transfer(5000).idempotencyKey(key));
    expect(again, allOf(hasStatus(201), hasHeader('idempotent-replayed', ['true'])));
    expect(again.data, first.data);
    expect(deps.transfers, hasLength(1));
  });

  test('a transfer without a key gets 422 at the header', () async {
    final res = await app.send(transfer(5000));
    expect(res, allOf(hasProblem(status: 422), hasIssue(code: 'cadence.required', pointer: '/header/idempotency-key')));
  });

  test('the scope keeps the keys of two anonymous clients apart', () async {
    const key = '5d1e2f3a-4b5c-4d6e-8f70-81a2b3c4d5e6';
    MkRequest donate(String client) => MkRequest.post(
      '/donations',
      data: {'to': 'acc_9', 'amountCents': 1000},
    ).header('x-client-id', client).idempotencyKey(key);
    await app.send(donate('client-a'));
    await app.send(donate('client-a'));
    await app.send(donate('client-b'));
    expect(deps.transfers, hasLength(2));
  });
}
// #enddocregion test
