import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  test('each group of App.build has a const default with nothing set', () {
    const idempotency = IdempotencyKeys<String>();
    expect(idempotency.store, isNull);
    expect(idempotency.policy.acceptBareToken, const IdempotencyPolicy().acceptBareToken);
    const effects = EffectHandling<String>();
    expect(effects.registry.routes, isEmpty);
    expect(effects.outbox, isNull);
    expect(effects.relay, isNotNull);
    const jobs = Jobs<String>();
    expect(jobs.registry.jobs, isEmpty);
    expect(jobs.store, isNull);
    const languages = Languages();
    expect(languages.messages, isA<EnglishIssueMessages>());
    expect(languages.others, isEmpty);
    expect(languages.defaultLanguage, 'en');
  });

  test('a group keeps the values that it gets', () {
    final store = FakeIdempotencyStore();
    final idempotency = IdempotencyKeys<FakeIdempotencyStore>(store: (deps) => deps);
    expect(idempotency.store!(store), same(store));
    const effects = EffectHandling<String>(relay: null);
    expect(effects.relay, isNull);
    const languages = Languages(defaultLanguage: 'de', others: {'en': EnglishIssueMessages()});
    expect(languages.defaultLanguage, 'de');
    expect(languages.others.keys, ['en']);
  });
}
