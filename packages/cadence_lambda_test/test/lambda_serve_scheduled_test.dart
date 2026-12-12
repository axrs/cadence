import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cadence_lambda_test/cadence_lambda_test.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// An event that goes through the outbox, with no eager delivery.
final class Created {
  const Created(this.id);
  final String id;

  static const contract = Contract<Created>(name: 'Created', schema: ObjectRule(_read), toData: _toData);

  static Checked<Created> _read(ObjectReader f) {
    final id = f.required('id', const TextRule(minLength: 1));
    return f.build(() => Created(id.value));
  }

  static Object? _toData(Created e) => {'id': e.id};
}

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

final class _Create extends ActionHandler<String> {
  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    ctx.effects.record(Created(incoming));
    return const Reply.noContent();
  }
}

/// An EventBridge rule event that runs each minute, as in the AWS documentation.
const _everyMinute = {
  'version': '0',
  'id': '53dc4d37-cffa-4f76-80c9-8b7d4a4d2eaa',
  'detail-type': 'Scheduled Event',
  'source': 'aws.events',
  'account': '123456789012',
  'time': '2026-12-09T03:00:00Z',
  'region': 'us-east-1',
  'resources': ['arn:aws:events:us-east-1:123456789012:rule/outbox-relay'],
  'detail': <String, Object?>{},
};

/// Builds an app whose route `Create` records an outbox effect in [outbox], and whose effect adds its id to [published].
MkApp<String> _relayApp(List<String> published, FakeOutboxStore outbox) => MkApp<String>(
  routes: [
    Route<String, String>.of(
      const Endpoint<String>(
        name: 'Create',
        method: HttpMethod.post,
        path: '/create/:id',
        incoming: RequestContract<String>(name: 'IncomingCreate', read: _readId),
        authentication: .none,
        idempotency: Idempotency.notApplicable(reason: 'a test'),
        responses: {204: ResponseSpec.empty()},
      ),
      (_) => _Create(),
    ),
  ],
  deps: 'deps',
  work: FakeUnitOfWork<String>(),
  effects: EffectHandling(
    registry: EffectRegistry<String>([
      EffectRoute.outbox<Created, String>(
        Created.contract,
        handle: (e, ctx, _) async {
          published.add(e.id);
          return Checked.ok;
        },
      ),
    ]),
    outbox: (_) => outbox,
  ),
  strict: false,
);

void main() {
  group('the relay-only Lambda of 14', () {
    late List<String> published;
    late FakeOutboxStore outbox;
    late MkRuntimeApi api;
    setUp(() async {
      published = <String>[];
      outbox = FakeOutboxStore();
      final mk = _relayApp(published, outbox);
      // The HTTP Lambda committed two entries. The relay Lambda delivers them.
      expect(await mk.send(MkRequest(HttpMethod.post, '/create/a')), hasStatus(204));
      expect(await mk.send(MkRequest(HttpMethod.post, '/create/b')), hasStatus(204));
      api = MkRuntimeApi()
        // The test gives the same value more than one time.
        // ignore: avoid-duplicate-cascades
        ..enqueue(_everyMinute)
        // ignore: avoid-duplicate-cascades
        ..enqueue(_everyMinute);
      await LambdaRuntime(api).serveScheduled(init: () => OutboxRelay.of(mk.app), run: (relay, _) => relay.runOnce());
    });

    test('answers the first event with the report of the delivery', () {
      expect((api.takeResponse() as Pass<Map<String, Object?>>).value, {
        'claimed': 2,
        'delivered': 2,
        'failed': 0,
        'dead': <Object?>[],
      });
    });

    test('claims nothing at the next event', () {
      api.takeResponse();
      expect((api.takeResponse() as Pass<Map<String, Object?>>).value['claimed'], 0);
    });

    test('delivers the pending entries', () {
      expect(published, ['a', 'b']);
      expect(outbox.pending, isEmpty);
    });
  });

  test('a relay that cannot start goes to /init/error, and a Fail of run goes to /invocation/error', () async {
    final noOutbox = App.build<String, String>(
      routes: const [],
      root: 'deps',
      work: const UnitOfWork.none(reason: 'a test'),
    ).valueOrNull!;
    final api = MkRuntimeApi()..enqueue(_everyMinute);
    expect(
      await LambdaRuntime(api).serveScheduled(init: () => OutboxRelay.of(noOutbox), run: (relay, _) => relay.runOnce()),
      isA<Fail<void>>(),
    );
    expect(api.takeInitError(), isA<Pass<LambdaError>>());

    final failing = MkRuntimeApi()..enqueue(_everyMinute);
    await LambdaRuntime(failing).serveScheduled<String>(
      init: () => const Pass('state'),
      run: (_, _) async => Fail(Issues.single(const Unavailable())),
    );
    expect((failing.takeError() as Pass<LambdaError>).value.message, contains('cadence.unavailable'));
  });
}
