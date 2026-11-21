import 'dart:async';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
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

void main() {
  test('a slow eager effect is cut off at the deadline, and the entries stay pending for the relay', () async {
    final handled = <String>[];
    // The slow effect waits for `release`, and completes `done`. Thus the test does not depend on the speed of the
    // machine.
    final release = Completer<void>();
    final done = Completer<void>();
    final outbox = FakeOutboxStore();
    final mk = MkApp<String>(
      routes: [Route<String, String>.of(_endpoint, (_) => _CreateTwo())],
      dependencies: 'deps',
      work: FakeUnitOfWork<String>(),
      effects: EffectHandling(
        registry: EffectRegistry<String>([
          EffectRoute.outbox<Created, String>(
            Created.contract,
            handle: (e, ctx, _) async {
              if (e.id == 'slow') await release.future;
              handled.add(e.id);
              if (e.id == 'slow') done.complete();
              return Checked.ok;
            },
            eager: true,
          ),
        ]),
        outbox: (_) => outbox,
      ),
      strict: false,
    );
    // The deadline gives the request time to start the slow effect, also on a slow machine.
    const timeout = Duration(milliseconds: 1500);
    final api = FakeRuntimeApi()
      ..enqueue(await MkEvents.apiGatewayV2(MkRequest(HttpMethod.post, '/create/slow')), timeout: timeout);
    // The slow effect does not complete before `release`. Thus `serve` returns only if the runtime stops to wait at
    // the margin before the deadline.
    await LambdaRuntime(api).serve(init: () => Pass(mk.app));

    // The runtime sent the response, and stopped to wait at the margin before the deadline.
    expect((api.takeResponse() as Pass<Map<String, Object?>>).value['statusCode'], 204);
    expect(api.log.last, 'GET /invocation/next');
    expect(outbox.pending, hasLength(2));
    expect(handled, isEmpty);

    // Lambda can continue the work in a later invocation. The slow effect then completes, but the next effect does
    // not start after the deadline. The relay delivers it.
    // `serve` returned at the margin before the deadline, or later. Thus after the margin, the deadline is in the past.
    // A longer wait on a slow machine does not change the result.
    await Future<void>.delayed(LambdaRuntime.afterResponseMargin + const Duration(milliseconds: 100));
    release.complete();
    await done.future;
    await pumpEventQueue();
    expect(handled, ['slow']);
    expect(outbox.pending.single.envelope.data, {'id': 'second'});
  });
}
