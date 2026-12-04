/// The conformance suite of the stores of outgoing webhooks.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';
import 'package:matcher/expect.dart';
import 'package:test_api/scaffolding.dart' show group, setUp, tearDown, test;

/// A store of outgoing webhooks in a conformance test.
abstract interface class WebhookStoreUnderTest {
  /// The store of the subscriptions. Each test gets a new, empty store.
  SubscriptionStore get subscriptions;

  /// The log of the attempts. Each test gets a new, empty log.
  DeliveryStore get deliveries;

  /// Removes the data of the store after the test.
  Future<void> close();
}

/// Runs the conformance suite on a store that [build] makes. The suite calls [build] one time for each test.
///
/// The suite checks these rules:
///
/// - A saved subscription comes back with each field, and a second save replaces it.
/// - `enabledFor` gives the enabled subscriptions of a type or of `*`, in the sequence of the ids.
/// - `failingSince` is the time of the first failure after the last delivery.
/// - `disable`, `enable` and `delete` change one subscription, and give `NotFound` for an unknown id.
/// - The log gives the attempts of one subscription, newest first, and `purge` removes the old attempts.
///
/// The times of the suite are whole seconds in UTC.
///
/// ```dart
/// runWebhookStoreConformance('InMemoryWebhookStore', () async => InMemoryWebhookStoreUnderTest());
/// ```
void runWebhookStoreConformance(String name, Future<WebhookStoreUnderTest> Function() build) {
  group('$name webhook store conformance', () {
    late WebhookStoreUnderTest underTest;

    setUp(() async => underTest = await build());
    tearDown(() => underTest.close());

    final suite = _WebhookSuite(() => underTest);
    _subscriptionTests(suite);
    _logTests(suite);
  });
}

/// The tests of the subscriptions: save, `enabledFor`, `failingSince`, `disable`, `enable` and `delete`.
void _subscriptionTests(_WebhookSuite suite) {
  test(
    'a saved subscription comes back with each field, and a second save replaces it',
    () => suite.saveReplaces(),
  );
  test(
    'enabledFor gives the enabled subscriptions of the type or of *, in the sequence of the ids',
    () => suite.enabledForSorts(),
  );
  test('failingSince is the time of the first failure after the last delivery', () => suite.failingSinceHolds());
  test('disable and enable change the state, and keep the other fields', () => suite.disableAndEnable());
  test('an unknown id gives NotFound, and delete removes one subscription', () => suite.unknownAndDelete());
}

/// The tests of the log of the attempts.
void _logTests(_WebhookSuite suite) {
  test('the log gives the attempts of one subscription, newest first, with each field', () => suite.logNewestFirst());
  test('purge removes each attempt before the time, and gives the number', () => suite.purgeRemovesOld());
}

/// The start time of the suite: whole seconds in UTC.
final _start = DateTime.utc(2026, 12, 13, 10);

/// The tests of the suite, and their shared steps. The store is the store of the current test.
final class _WebhookSuite {
  _WebhookSuite(this._underTest);

  final WebhookStoreUnderTest Function() _underTest;

  /// The store of the subscriptions of the current test.
  SubscriptionStore get store => _underTest().subscriptions;

  /// The log of the attempts of the current test.
  DeliveryStore get log => _underTest().deliveries;

  /// Gives a subscription with the [id], two secrets and the event [types].
  WebhookSubscription subscription(String id, {Set<String> types = const {'product.changed'}}) => .new(
    id: SubscriptionId(id),
    url: Uri.parse('https://hooks.example.com/$id?a=1'),
    secrets: const ['whsec_bmV3IHNpZ25pbmcga2V5IDEyMzQ=', 'whsec_b2xkIHNpZ25pbmcga2V5IDEyMzQ='],
    eventTypes: types,
  );

  /// Gives the stored subscription [id]. The subscription must be in the store.
  Future<WebhookSubscription> found(String id) async => (await store.find(SubscriptionId(id))).valueOrNull!;

  /// Gives each field of the subscription [s] as text, or `none`.
  String describe(WebhookSubscription? s) => s == null
      ? 'none'
      : [
          s.id,
          '${s.url}',
          s.secrets.join(' '),
          (s.eventTypes.toList()..sort()).join(','),
          s.state.name,
          '${s.failingSince?.toUtc() ?? 'null'}',
          '${s.disabledAt?.toUtc() ?? 'null'}',
          s.disabledReason ?? 'null',
        ].join(' | ');

  /// Gives the attempt [number] of the subscription [subscriptionId], [number] minutes after the start.
  WebhookAttempt attempt(String subscriptionId, int number, {AttemptOutcome outcome = .failed}) => .new(
    subscriptionId: SubscriptionId(subscriptionId),
    messageId: const MessageId('msg_1'),
    eventType: 'product.changed',
    attempt: number,
    at: _start.add(Duration(minutes: number)),
    outcome: outcome,
    status: outcome == .delivered ? 204 : null,
    error: outcome == .delivered ? null : 'timeout',
    duration: const Duration(milliseconds: 250),
  );

  /// Gives each field of the attempt [a] as text.
  String row(WebhookAttempt a) => [
    a.subscriptionId,
    a.messageId,
    a.eventType,
    a.attempt,
    a.at.toUtc(),
    a.outcome.name,
    a.status,
    a.error,
    a.duration,
  ].join(' | ');

  Future<void> saveReplaces() async {
    final first = subscription('sub_1', types: const {'product.changed', 'product.deleted'});
    expect(await store.save(first), isA<Pass<void>>());
    expect(describe(await found('sub_1')), describe(first));
    expect((await store.find(const SubscriptionId('sub_9'))).valueOrNull, isNull);
    final second = subscription('sub_1', types: const {'*'});
    await store.save(second);
    expect(describe(await found('sub_1')), describe(second));
  }

  Future<void> enabledForSorts() async {
    await store.save(subscription('sub_3'));
    await store.save(subscription('sub_1', types: const {'*'}));
    await store.save(subscription('sub_2', types: const {'order.paid'}));
    await store.save(subscription('sub_4'));
    await store.disable(const SubscriptionId('sub_4'), at: _start, reason: 'test');
    final ids = [for (final s in (await store.enabledFor('product.changed')).valueOrNull!) s.id];
    expect(ids, ['sub_1', 'sub_3']);
  }

  Future<void> failingSinceHolds() async {
    await store.save(subscription('sub_1'));
    final later = _start.add(const Duration(hours: 1));
    expect(
      (await store.recordOutcome(
        const SubscriptionId('sub_1'),
        delivered: false,
        at: _start,
      )).valueOrNull?.failingSince,
      _start,
    );
    expect(
      (await store.recordOutcome(const SubscriptionId('sub_1'), delivered: false, at: later)).valueOrNull?.failingSince,
      _start,
    );
    expect((await found('sub_1')).failingSince, _start);
    expect(
      (await store.recordOutcome(const SubscriptionId('sub_1'), delivered: true, at: later)).valueOrNull?.failingSince,
      isNull,
    );
    expect((await found('sub_1')).failingSince, isNull);
  }

  Future<void> disableAndEnable() async {
    await store.save(subscription('sub_1'));
    await store.recordOutcome(const SubscriptionId('sub_1'), delivered: false, at: _start);
    final at = _start.add(const Duration(days: 5));
    expect(await store.disable(const SubscriptionId('sub_1'), at: at, reason: 'failing for 5 days'), isA<Pass<void>>());
    final disabled = await found('sub_1');
    expect(
      [disabled.state, disabled.disabledAt, disabled.disabledReason],
      [SubscriptionState.disabled, at, 'failing for 5 days'],
    );
    expect(disabled.failingSince, _start);
    expect(
      (await store.recordOutcome(const SubscriptionId('sub_1'), delivered: false, at: at)).valueOrNull?.state,
      SubscriptionState.disabled,
    );
    expect(await store.enable(const SubscriptionId('sub_1')), isA<Pass<void>>());
    expect(describe(await found('sub_1')), describe(subscription('sub_1')));
  }

  Future<void> unknownAndDelete() async {
    await store.save(subscription('sub_1'));
    await store.save(subscription('sub_2'));
    Object? code(Checked<Object?> result) => result.issuesOrNull?.firstOrNull?.code;
    expect(
      code(await store.recordOutcome(const SubscriptionId('sub_9'), delivered: true, at: _start)),
      'cadence.not_found',
    );
    expect(code(await store.disable(const SubscriptionId('sub_9'), at: _start, reason: 'x')), 'cadence.not_found');
    expect(code(await store.enable(const SubscriptionId('sub_9'))), 'cadence.not_found');
    expect(code(await store.delete(const SubscriptionId('sub_9'))), 'cadence.not_found');
    expect(await store.delete(const SubscriptionId('sub_1')), isA<Pass<void>>());
    expect((await store.find(const SubscriptionId('sub_1'))).valueOrNull, isNull);
    expect((await store.find(const SubscriptionId('sub_2'))).valueOrNull, isNotNull);
  }

  Future<void> logNewestFirst() async {
    for (final a in [
      attempt('sub_1', 1),
      attempt('sub_2', 1),
      attempt('sub_1', 3, outcome: .delivered),
      attempt('sub_1', 2),
    ]) {
      expect(await log.record(a), isA<Pass<void>>());
    }
    final rows = [for (final a in (await log.attempts(const SubscriptionId('sub_1'))).valueOrNull!) row(a)];
    expect(rows, [row(attempt('sub_1', 3, outcome: .delivered)), row(attempt('sub_1', 2)), row(attempt('sub_1', 1))]);
    expect((await log.attempts(const SubscriptionId('sub_1'), limit: 1)).valueOrNull, hasLength(1));
    expect((await log.attempts(const SubscriptionId('sub_9'))).valueOrNull, isEmpty);
  }

  Future<void> purgeRemovesOld() async {
    for (var i = 1; i <= 4; i++) {
      await log.record(attempt('sub_1', i));
    }
    expect((await log.purge(before: _start.add(const Duration(minutes: 3)))).valueOrNull, 2);
    expect([for (final a in (await log.attempts(const SubscriptionId('sub_1'))).valueOrNull!) a.attempt], [4, 3]);
  }
}

/// The in-memory store in the conformance suite.
final class InMemoryWebhookStoreUnderTest implements WebhookStoreUnderTest {
  /// Makes the store.
  InMemoryWebhookStoreUnderTest() : _store = InMemoryWebhookStore();

  final InMemoryWebhookStore _store;

  @override
  // The interface names the getter.
  // ignore: match-getter-setter-field-names
  SubscriptionStore get subscriptions => _store;

  @override
  // The interface names the getter.
  // ignore: match-getter-setter-field-names
  DeliveryStore get deliveries => _store;

  @override
  Future<void> close() async {}
}
