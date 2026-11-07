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
              if (e.id == 'slow') await Future<void>.delayed(const Duration(seconds: 1));
              handled.add(e.id);
              return Checked.ok;
            },
            eager: true,
          ),
        ]),
        outbox: (_) => outbox,
      ),
      strict: false,
    );
    final api = FakeRuntimeApi()
      ..enqueue(
        await MkEvents.apiGatewayV2(MkRequest(HttpMethod.post, '/create/slow')),
        timeout: const Duration(milliseconds: 400),
      );
    final watch = Stopwatch()..start();
    await LambdaRuntime(api).serve(init: () => Pass(mk.app));
    watch.stop();

    // The runtime sent the response, and stopped to wait at the margin before the deadline.
    expect((api.takeResponse() as Pass<Map<String, Object?>>).value['statusCode'], 204);
    expect(watch.elapsed, lessThan(const Duration(milliseconds: 900)));
    expect(api.log.last, 'GET /invocation/next');
    expect(outbox.pending, hasLength(2));
    expect(handled, isEmpty);

    // Lambda can continue the work in a later invocation. The slow effect then completes, but the next effect does
    // not start after the deadline. The relay delivers it.
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    expect(handled, ['slow']);
    expect(outbox.pending.single.envelope.data, {'id': 'second'});
  });
}
