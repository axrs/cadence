import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// An event that goes through the outbox.
final class NoteSaved {
  const NoteSaved(this.noteId);
  final String noteId;

  static const contract = Contract<NoteSaved>(name: 'NoteSaved', schema: ObjectRule(_read), toData: _toData);

  static Checked<NoteSaved> _read(ObjectReader f) {
    final id = f.required('noteId', const TextRule(minLength: 1));
    return f.build(() => NoteSaved(id.value));
  }

  static Object? _toData(NoteSaved e) => {'noteId': e.noteId};
}

/// An event that goes through the outbox, and that the app does not deliver after the response.
final class NoteIndexed {
  const NoteIndexed(this.noteId);
  final String noteId;

  static const contract = Contract<NoteIndexed>(name: 'NoteIndexed', schema: ObjectRule(_read), toData: _toData);

  static Checked<NoteIndexed> _read(ObjectReader f) {
    final id = f.required('noteId', const TextRule(minLength: 1));
    return f.build(() => NoteIndexed(id.value));
  }

  static Object? _toData(NoteIndexed e) => {'noteId': e.noteId};
}

/// An effect that goes after the commit.
final class Purged {
  const Purged(this.path);
  final String path;
}

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

/// Records three effects. If the id is `missing`, gives `404`. If the id is `quiet`, records no effect.
final class _Save extends ActionHandler<String> {
  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    if (incoming == 'quiet') return const Reply.noContent();
    ctx.effects
      ..record(NoteSaved(incoming))
      ..record(NoteIndexed(incoming))
      ..record(Purged('/notes/$incoming'));
    if (incoming == 'missing') return Reply.fail(NotFound('note', id: incoming));
    return const Reply.noContent();
  }
}

final _route = Route<String, String>.of(
  const Endpoint<String>(
    name: 'SaveNote',
    method: HttpMethod.post,
    path: '/notes/:id',
    incoming: RequestContract<String>(name: 'IncomingSaveNote', read: _readId),
    authentication: .none,
    idempotency: Idempotency.notApplicable(reason: 'a test'),
    responses: {204: ResponseSpec.empty()},
    issues: {NotFound.info},
  ),
  (_) => _Save(),
);

void main() {
  late List<String> failing;

  setUp(() => failing = []);

  EffectRegistry<String> effects() => EffectRegistry<String>([
    EffectRoute.outbox<NoteSaved, String>(
      NoteSaved.contract,
      handle: (e, ctx, _) async => failing.contains('saved') ? Fail(Issues.single(const Unavailable())) : Checked.ok,
      eager: true,
    ),
    EffectRoute.outbox<NoteIndexed, String>(NoteIndexed.contract, handle: (e, ctx, _) async => Checked.ok),
    EffectRoute.afterCommit<Purged, String>(
      handle: (e, ctx, _) async => failing.contains('purged') ? Fail(Issues.single(const Unavailable())) : Checked.ok,
    ),
  ]);

  MkApp<String> app({AfterResponseMode afterResponse = .beforeSendReturns}) => MkApp<String>(
    routes: [_route],
    deps: 'deps',
    effects: EffectHandling(registry: effects()),
    afterResponse: afterResponse,
    strict: false,
  );

  group('the default outbox store keeps the records of a work only if the work commits', () {
    late FakeUnitOfWork<String> work;
    late MkApp<String> shop;
    setUp(() {
      work = FakeUnitOfWork<String>();
      shop = MkApp<String>(
        routes: [_route],
        deps: 'deps',
        effects: EffectHandling(registry: effects()),
        work: work,
        strict: false,
      );
    });

    List<String> types() => [for (final record in (shop.outbox! as FakeOutboxStore).records) record.envelope.type];

    test('a commit that fails keeps no record', () async {
      work.failNextCommit();
      expect(await shop.send(MkRequest.post('/notes/n_1')), hasStatus(500));
      expect(types(), isEmpty);
    });

    test('a commit that fails as a concurrent update and passes on the retry keeps each record one time', () async {
      work.failNextCommitAsRetryable();
      expect(await shop.send(MkRequest.post('/notes/n_1')), hasStatus(204));
      expect(types(), ['NoteSaved', 'NoteIndexed']);
    });
  });

  test('res.effects gives each effect with its delivery and its state after the response', () async {
    final res = await app().send(MkRequest.post('/notes/n_1'));
    expect(
      res.effects,
      orderedEquals([
        isRecordedEffect<NoteSaved>(
          delivery: EffectDelivery.outbox,
          eager: true,
          status: EffectStatus.delivered,
        ).having((e) => e.noteId, 'noteId', 'n_1'),
        isRecordedEffect<NoteIndexed>(delivery: EffectDelivery.outbox, eager: false, status: EffectStatus.stored),
        isRecordedEffect<Purged>(delivery: EffectDelivery.afterCommit, status: EffectStatus.delivered),
      ]),
    );
  });

  test('in AfterResponseMode.deferred, the effects wait until settle', () async {
    final mk = app(afterResponse: .deferred);
    final res = await mk.send(MkRequest.post('/notes/n_1'));
    expect(res.effects.map((e) => e.status), [EffectStatus.pending, EffectStatus.stored, EffectStatus.pending]);
    await mk.settle();
    expect(res.effects.map((e) => e.status), [EffectStatus.delivered, EffectStatus.stored, EffectStatus.delivered]);
  });

  test('a delivery that fails after the response is failed', () async {
    failing = ['saved', 'purged'];
    final res = await app().send(MkRequest.post('/notes/n_1'));
    expect(
      res.effects,
      orderedEquals([
        isRecordedEffect<NoteSaved>(status: EffectStatus.failed),
        isRecordedEffect<NoteIndexed>(status: EffectStatus.stored),
        isRecordedEffect<Purged>(status: EffectStatus.failed),
      ]),
    );
  });

  test('a request that rolls back discards each effect', () async {
    final res = await app().send(MkRequest.post('/notes/missing'));
    expect(res, hasStatus(404));
    expect(res.effects, hasLength(3));
    expect(res.effects, everyElement(isRecordedEffect<Object>(status: EffectStatus.discarded)));
    expect(res, isNot(hasNoEffects));
  });

  test('hasNoEffects matches a response with no recorded effect', () async {
    expect(await app().send(MkRequest.post('/notes/quiet')), hasNoEffects);
  });

  test('isRecordedEffect tells why it does not match', () async {
    final res = await app().send(MkRequest.post('/notes/n_1'));
    final saved = res.effects.first;
    expect(saved, isNot(isRecordedEffect<Purged>()));
    expect(saved, isNot(isRecordedEffect<NoteSaved>().having((e) => e.noteId, 'noteId', 'n_2')));
    final description = StringDescription();
    final state = <Object?, Object?>{};
    final matcher = isRecordedEffect<NoteSaved>(status: EffectStatus.stored);
    matcher.matches(saved, state);
    matcher.describeMismatch(saved, description, state, false);
    expect(description.toString(), 'has status EffectStatus:<EffectStatus.delivered>');
  });

  group('MkApp.relay', () {
    test('delivers an eager effect that the dispatch after the response did not deliver', () async {
      failing = ['saved'];
      final mk = app();
      await mk.send(MkRequest.post('/notes/n_1'));
      final outbox = mk.outbox! as FakeOutboxStore;
      expect(outbox.pending, hasLength(2));
      failing = [];
      final report = (await mk.relay(eagerGrace: .zero).runOnce()).valueOrNull!;
      expect((report.claimed, report.delivered), (2, 2));
      expect(outbox.pending, isEmpty);
    });

    test('uses the clock of the app, so a retried effect becomes due after clock.advance', () async {
      failing = ['saved'];
      final mk = app();
      await mk.send(MkRequest.post('/notes/n_1'));
      final relay = mk.relay(eagerGrace: .zero);
      final first = (await relay.runOnce()).valueOrNull!;
      expect((first.claimed, first.delivered), (2, 1));
      failing = [];
      mk.clock.advance(const Duration(days: 1));
      final second = (await relay.runOnce()).valueOrNull!;
      expect((second.claimed, second.delivered), (1, 1));
      expect((mk.outbox! as FakeOutboxStore).pending, isEmpty);
    });

    test('fails the test if the app has no outbox', () {
      final mk = MkApp<String>(routes: [_route], deps: 'deps', strict: false);
      expect(mk.relay, throwsA(isA<TestFailure>()));
    });
  });
}
