import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';
import 'package:tutorial_step_07/service/app.dart';
import 'package:tutorial_step_07/service/effects.dart';
import 'package:tutorial_step_07/service/product_feed.dart';
import 'package:tutorial_step_07/service/staff.dart';

// #docregion test
void main() {
  late MemoryProductFeed feed;
  late MkApp<ShopDeps> app;

  setUp(() {
    feed = MemoryProductFeed();
    app = MkApp(
      routes: serviceRoutes,
      authenticator: const StaffAuthenticator(),
      effects: EffectHandling(registry: shopEffects),
      dependencies: ShopDeps.fake(feed: feed),
    );
  });

  MkRequest create(Map<String, Object?> data) => MkRequest.post('/products', data: data).bearer('local-editor');

  test('a request again with the same key gets the first response, and creates one product', () async {
    final data = {'name': 'Floor lamp', 'priceCents': 12900};
    final first = await app.send(create(data).idempotencyKey('9f8b6c2e-0a51-4d7e-b3c4-1e2f3a4b5c6d'));
    final again = await app.send(create(data).idempotencyKey('9f8b6c2e-0a51-4d7e-b3c4-1e2f3a4b5c6d'));
    expect((first.status, again.status), (201, 201));
    expect(again.data, first.data);
    expect(feed.messages, ['New product: Floor lamp (prd_1)']);
  });

  test('the same key with a different body gets 422', () async {
    await app.send(
      create({'name': 'Floor lamp', 'priceCents': 12900}).idempotencyKey('9f8b6c2e-0a51-4d7e-b3c4-1e2f3a4b5c6d'),
    );
    final res = await app.send(
      create({'name': 'Desk lamp', 'priceCents': 4500}).idempotencyKey('9f8b6c2e-0a51-4d7e-b3c4-1e2f3a4b5c6d'),
    );
    expect(res, allOf(hasProblem(status: 422), hasIssue(code: 'cadence.idempotency_key_reused')));
  });

  test('a request that fails sends no message', () async {
    await app.send(create({'name': 'Floor lamp', 'priceCents': 12900}));
    expect(await app.send(create({'name': 'Floor lamp', 'priceCents': 1})), hasProblem(status: 409));
    expect(feed.messages, hasLength(1));
  });
}
// #enddocregion test
