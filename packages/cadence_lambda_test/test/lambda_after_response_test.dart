import 'dart:async';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cadence_lambda_test/cadence_lambda_test.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// An event that goes through the outbox, with eager delivery.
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

/// Records two `Created` effects: the id, and `second`.
final class _CreateTwo extends ActionHandler<String> {
  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    ctx.effects
      ..record(Created(incoming))
      ..record(const Created('second'));
    return const Reply.noContent();
  }
}

const _endpoint = Endpoint<String>(
  name: 'Create',
  method: HttpMethod.post,
  path: '/create/:id',
  incoming: RequestContract<String>(name: 'IncomingCreate', read: _readId),
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'a test'),
  responses: {204: ResponseSpec.empty()},
);

/// The handler of the effects. The effect `slow` waits for [release], and then completes [done].
final class _SlowEffect {
  _SlowEffect(this.handled, this.release, this.done);

  /// The ids of the effects that the handler completed, in sequence.
  final List<String> handled;

  /// Lets the effect `slow` continue.
  final Completer<void> release;

  /// Completes when the effect `slow` is complete.
  final Completer<void> done;

  /// Handles the effect [e].
  Future<Checked<void>> call(Created e) async {
    if (e.id != 'slow') return _add(e.id);
    await release.future;
    _add(e.id);
    done.complete();
    return Checked.ok;
  }

  Checked<void> _add(String id) {
    handled.add(id);
    return Checked.ok;
  }
}

/// Builds an app whose route records two eager effects in [outbox], with the handler [effect].
MkApp<String> _slowApp(FakeOutboxStore outbox, _SlowEffect effect) => MkApp<String>(
  routes: [Route<String, String>.of(_endpoint, (_) => _CreateTwo())],
  deps: 'deps',
  work: FakeUnitOfWork<String>(),
  effects: EffectHandling(
    registry: EffectRegistry<String>([
      EffectRoute.outbox<Created, String>(Created.contract, handle: (e, ctx, _) => effect(e), eager: true),
    ]),
    outbox: (_) => outbox,
  ),
  strict: false,
);

void main() {
  group('a slow eager effect', () {
    late List<String> handled;
    late Completer<void> release;
    late Completer<void> done;
    late FakeOutboxStore outbox;
    late MkRuntimeApi api;
    setUp(() async {
      handled = <String>[];
      // The slow effect waits for `release`, and completes `done`. Thus the test does not depend on the speed of the
      // machine.
      release = Completer<void>();
      done = Completer<void>();
      outbox = FakeOutboxStore();
      final mk = _slowApp(outbox, _SlowEffect(handled, release, done));
      // The deadline gives the request time to start the slow effect, also on a slow machine.
      api = MkRuntimeApi()
        ..enqueue(
          await MkEvents.apiGatewayV2(MkRequest(HttpMethod.post, '/create/slow')),
          timeout: const Duration(milliseconds: 1500),
        );
      // The slow effect does not complete before `release`. Thus `serve` returns only if the runtime stops to wait
      // at the margin before the deadline.
      await LambdaRuntime(api).serve(init: () => Pass(mk.app));
    });

    test('does not stop the response, and the runtime stops to wait at the margin before the deadline', () {
      expect((api.takeResponse() as Pass<Map<String, Object?>>).value['statusCode'], 204);
      expect(api.log.last, 'GET /invocation/next');
    });

    test('leaves the entries pending for the relay at the deadline', () {
      expect(outbox.pending, hasLength(2));
      expect(handled, isEmpty);
    });

    test('completes in a later invocation, but the next effect does not start after the deadline', () async {
      // `serve` returned at the margin before the deadline, or later. Thus after the margin, the deadline is in the
      // past. A longer wait on a slow machine does not change the result.
      await Future<void>.delayed(LambdaRuntime.afterResponseMargin + const Duration(milliseconds: 100));
      release.complete();
      await done.future;
      await pumpEventQueue();
      expect(handled, ['slow']);
      expect(outbox.pending.single.envelope.data, {'id': 'second'});
    });
  });
}
