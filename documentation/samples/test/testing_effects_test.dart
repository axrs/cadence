import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/testing/effects.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// An inbox that keeps each text. If [down] is `true`, it fails.
final class FakeInbox implements Inbox {
  bool down = false;
  final texts = <String>[];

  @override
  Future<Checked<void>> notify(String text) async {
    if (down) return Fail(Issues.single(const UpstreamTimedOut('inbox')));
    texts.add(text);
    return const Pass(null);
  }
}

void main() {
  late FakeInbox inbox;
  late FakeOutboxStore outbox;

  // #docregion effects
  MkApp<InboxDeps> appOf({AfterResponseMode afterResponse = .beforeSendReturns}) => MkApp(
    routes: inboxRoutes,
    dependencies: (notes: <String>[], inbox: inbox),
    effects: EffectHandling(registry: inboxEffects, outbox: (_) => outbox),
    afterResponse: afterResponse,
  );

  setUp(() {
    inbox = FakeInbox();
    outbox = FakeOutboxStore();
  });

  test('the handler records the event, and the engine delivers it after the response', () async {
    final res = await appOf().send(MkRequest.post('/notes', data: {'text': 'Buy milk'}));
    expect(
      res.effects,
      orderedEquals([
        isRecordedEffect<NoteAdded>(
          delivery: EffectDelivery.outbox,
          eager: true,
          status: EffectStatus.delivered,
        ).having((event) => event.text, 'text', 'Buy milk'),
      ]),
    );
    expect(inbox.texts, ['Buy milk']);
  });

  test('in deferred mode, the client gets the response before the inbox gets the event', () async {
    final app = appOf(afterResponse: .deferred);
    await app.send(MkRequest.post('/notes', data: {'text': 'Buy milk'}));
    expect(app.pending, 1);
    expect(inbox.texts, isEmpty);
    await app.settle();
    expect(inbox.texts, ['Buy milk']);
  });

  test('if the inbox is down, the event stays in the outbox, and the relay delivers it later', () async {
    final app = appOf();
    inbox.down = true;
    final res = await app.send(MkRequest.post('/notes', data: {'text': 'Buy milk'}));
    expect(res.effects, orderedEquals([isRecordedEffect<NoteAdded>(status: EffectStatus.failed)]));
    expect(outbox.pending, hasLength(1));

    inbox.down = false;
    expect(await app.jobs.relay(), 1);
    expect(outbox.withStatus(.delivered), hasLength(1));
    expect(inbox.texts, ['Buy milk']);
  });
  // #enddocregion effects

  test('a refused request records no effect', () async {
    final res = await appOf().send(MkRequest.post('/notes', data: {'text': 7}));
    expect(res, allOf(hasStatus(422), hasNoEffects));
  });
}
