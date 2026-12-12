import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cadence_lambda_test/cadence_lambda_test.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

final class _Hello extends ActionHandler<Object?> {
  _Hello(Object? _);

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async => const Reply.noContent();
}

App<Object?, Object?> helloApp() => App.build<Object?, Object?>(
  routes: [
    Route<Object?, Object?>.of(
      Endpoint<Object?>(
        name: 'Hello',
        method: HttpMethod.get,
        path: '/hello',
        incoming: RequestContract<Object?>(name: 'IncomingHello', read: (r) => r.build(() => null)),
        authentication: .none,
        responses: const {204: ResponseSpec.empty()},
      ),
      _Hello.new,
    ),
  ],
  root: null,
  work: const UnitOfWork.none(reason: 'a test'),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

void main() {
  late FakeRuntimeApiServer server;
  setUp(() async {
    server = FakeRuntimeApiServer();
    expect(await server.start(), isA<Pass<Uri>>());
  });
  tearDown(() => server.stop());

  group('a runtime over HTTP', () {
    late Future<Checked<void>> serving;
    setUp(() {
      final client = HttpLambdaRuntimeClient(server.api!);
      addTearDown(client.close);
      serving = LambdaRuntime(client).serve(init: () => Pass(helloApp()));
    });

    test('gets an event and sends the answer of the app', () async {
      final ok = server.enqueue(
        await MkEvents.apiGatewayV2(MkRequest.get('/hello')),
        traceId: 'Root=1-5759e988-bd862e3fe1be46a994272793',
      );
      final answer = (await server.result(ok) as Pass<MkInvocationResult>).value;
      expect(((answer.payload! as Map<String, Object?>)['statusCode'], answer.failed), (204, false));
    });

    test('waits in next for an event, and sends the error of a bad event', () async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final bad = server.enqueue({'Records': <Object?>[]});
      final error = (await server.result(bad) as Pass<MkInvocationResult>).value.error!;
      expect(error.type, 'Runtime.InvocationError');
      expect(error.message, contains('No event format'));
    });

    test('stops with a Fail when the server stops', () async {
      await server.result(server.enqueue(await MkEvents.apiGatewayV2(MkRequest.get('/hello'))));
      await server.result(server.enqueue({'Records': <Object?>[]}));
      await server.stop();
      expect(await serving, isA<Fail<void>>());
      // The last `next` can come before or after the stop.
      expect(server.log.take(4), [
        'GET /invocation/next',
        'POST /invocation/request-1/response',
        'GET /invocation/next',
        'POST /invocation/request-2/error',
      ]);
    });
  });

  test('an init error comes to initError', () async {
    final client = HttpLambdaRuntimeClient(server.api!);
    addTearDown(client.close);
    final started = LambdaRuntime(
      client,
    ).serve<Object?, Object?>(init: () => Fail(Issues.single(const Required(), at: IssuePath.root / 'db')));
    final error = (await server.initError() as Pass<LambdaError>).value;
    expect(error.type, 'Runtime.InitError');
    expect(error.message, contains('cadence.required'));
    expect(await started, isA<Fail<void>>());
  });

  test('an unknown invocation and a path that is not of the API give a Fail or 404', () async {
    expect(await server.result('nope'), isA<Fail<MkInvocationResult>>());
    final client = HttpLambdaRuntimeClient(server.api!);
    addTearDown(client.close);
    expect(await client.respond('nope', {'a': 1}), isA<Fail<void>>());
  });
}
