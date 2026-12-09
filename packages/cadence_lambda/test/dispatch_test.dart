import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cadence_lambda/src/dispatch.dart' show routeKeyOf;
import 'package:test/test.dart';

import 'alb_format_test.dart' show albEvent;
import 'api_gateway_v1_format_test.dart' show v1Event;
import 'api_gateway_v2_format_test.dart' show echoApp, readNothing, v2Event;
import 'lambda_runtime_test.dart' show ScriptedClient;

/// Answers the [event] with the app of [dispatch], and gives the status of the response.
Future<Object?> statusOf(Dispatch dispatch, Map<String, Object?> event, {App<Object?, Object?>? served}) async {
  final app = served ?? echoApp();
  final dispatcher = (dispatch.prepare(app) as Pass<Dispatcher>).value;
  final reply = await LambdaRuntime.answer(
    app,
    EventFormats.auto(),
    Invocation(requestId: 'inv_1', deadline: DateTime.utc(2030), functionArn: 'arn:test', payload: event),
    dispatcher: dispatcher,
  );
  return switch (reply) {
    Pass(:final value) => ((value as BufferedReply).payload! as Map<String, Object?>)['statusCode'],
    Fail(:final issues) => issues,
  };
}

Map<String, Object?> v2With({required String routeKey, String path = '/echo/ann', Map<String, Object?>? headers}) =>
    v2Event(path: path, query: '', headers: headers ?? const {})..['routeKey'] = routeKey;

/// An app with the route /items in two versions, and a route key of each version.
App<Object?, Object?> _versionedApp() {
  Route<Object?, Object?> items(String name, Versions versions) => Route<Object?, Object?>.of(
    Endpoint<Map<String, Object?>>(
      name: name,
      method: HttpMethod.get,
      path: '/items',
      incoming: const RequestContract<Map<String, Object?>>(name: 'IncomingItems', read: readNothing),
      authentication: .none,
      responses: const {},
      versions: versions,
    ),
    (_) => _Named(name),
  );
  return App.build<Object?, Object?>(
    routes: [
      items('ItemsV1', const Versions.range(from: ApiVersion.major(1), until: ApiVersion.major(2))),
      items('Items', const Versions.from(ApiVersion.major(2))),
    ],
    root: null,
    work: const UnitOfWork.none(reason: 'a test of the dispatch'),
    versions: VersionPolicy(
      scheme: .major,
      versions: [
        VersionInfo(const ApiVersion.major(1), released: DateTime.utc(2026)),
        VersionInfo(const ApiVersion.major(2), released: DateTime.utc(2026, 6)),
      ],
      sources: const [VersionSource.header('api-version')],
    ),
    observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
  ).valueOrNull!;
}

/// A request for /bytes with the route [name] in the header x-api-handler-name.
RawRequest _requestFor(String name) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse('http://localhost/bytes'),
  headers: Headers.of({'x-api-handler-name': name}),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

void main() {
  group('routeKeyOf', () {
    test('gives the route key of API Gateway v2 and v1, and null for \$default and a load balancer', () {
      expect(routeKeyOf(v2With(routeKey: 'GET /echo/{name}')), 'GET /echo/{name}');
      expect(routeKeyOf(v2With(routeKey: r'$default')), isNull);
      expect(routeKeyOf(v1Event()), 'GET /echo/{name}');
      expect(routeKeyOf(albEvent()), isNull);
    });
  });

  group('byRouteKeyOrPath', () {
    final dispatch = Dispatch.byRouteKeyOrPath();

    test('serves the event with only the route of the route key', () async {
      expect(await statusOf(dispatch, v2With(routeKey: 'GET /echo/{name}')), 200);
      expect(await statusOf(dispatch, v1Event()), 200);
      expect(await statusOf(dispatch, v2With(routeKey: 'GET /bytes', path: '/echo/ann')), 404);
    });

    for (final version in ['1', '2']) {
      test('serves the version $version of a route with the same route key', () async {
        final event = v2With(routeKey: 'GET /items', path: '/items', headers: {'api-version': version});
        expect(await statusOf(dispatch, event, served: _versionedApp()), 204);
      });
    }

    test(r'without a known route key, finds the route by the path', () async {
      expect(await statusOf(dispatch, v2With(routeKey: r'$default')), 200);
      expect(await statusOf(dispatch, v2With(routeKey: 'ANY /{proxy+}', path: '/bytes')), 200);
      expect(await statusOf(dispatch, albEvent(path: '/bytes')), 200);
      expect(await statusOf(dispatch, albEvent(path: '/nowhere')), 404);
    });
  });

  group('byName', () {
    final dispatch = Dispatch.byName('x-api-handler-name');

    test('serves the event with only the route that the header names', () async {
      expect(
        await statusOf(
          dispatch,
          v2With(routeKey: r'$default', path: '/bytes', headers: {'x-api-handler-name': 'Bytes'}),
        ),
        200,
      );
      expect(
        await statusOf(
          dispatch,
          v2With(routeKey: r'$default', path: '/bytes', headers: {'x-api-handler-name': 'Echo'}),
        ),
        404,
      );
    });

    test('without the header, finds the route by the path', () async {
      expect(await statusOf(dispatch, v2With(routeKey: r'$default', path: '/bytes')), 200);
    });

    test('a header that names no route gives a Fail', () async {
      final result = await statusOf(dispatch, v2With(routeKey: r'$default', headers: {'x-api-handler-name': 'Nope'}));
      expect((result! as Issues).single.kind, isA<NotFound>());
    });

    group('a dispatcher of the echo app', () {
      late Checked<App<Object?, Object?>> Function(String) serve;
      setUp(() {
        final dispatcher = dispatch.prepare(echoApp()).valueOrNull!;
        serve = (name) => dispatcher(const <String, Object?>{}, _requestFor(name));
      });

      test('gives a Fail at its path for each of many unknown names', () {
        final issues = List.generate(10000, (i) => serve('Nope$i').issuesOrNull!.single);
        expect(issues.map((issue) => issue.kind), everyElement(isA<NotFound>()));
        expect(issues.last.at, IssuePath.root / 'routes' / 'Nope9999');
      });

      test('keeps one app for a known name', () {
        final first = serve('Bytes').valueOrNull;
        expect(first, isNotNull);
        expect(serve('Bytes').valueOrNull, same(first));
        expect(serve('Echo').valueOrNull, isNot(same(first)));
      });
    });
  });

  group('byEnv', () {
    test('serves each event with only the route that the variable names', () async {
      final dispatch = Dispatch.byEnv('CADENCE_ROUTE', environment: {'CADENCE_ROUTE': 'Bytes'});
      expect(await statusOf(dispatch, v2With(routeKey: r'$default', path: '/bytes')), 200);
      expect(await statusOf(dispatch, v2With(routeKey: r'$default')), 404);
    });

    test('a variable that is not set, or that names no route, gives a Fail', () {
      final missing = Dispatch.byEnv('CADENCE_ROUTE', environment: const {}).prepare(echoApp());
      expect((missing as Fail).issues.single.kind, isA<Required>());
      final unknown = Dispatch.byEnv('CADENCE_ROUTE', environment: {'CADENCE_ROUTE': 'Nope'}).prepare(echoApp());
      expect((unknown as Fail).issues.single.kind, isA<NotFound>());
    });
  });

  group('LambdaRuntime.serve', () {
    test('a dispatch that cannot prepare the app goes to /init/error', () async {
      final client = ScriptedClient([v2Event()]);
      final result = await LambdaRuntime(client).serve(
        init: () => Pass(echoApp()),
        dispatch: Dispatch.byEnv('CADENCE_ROUTE', environment: const {}),
      );
      expect(result, isA<Fail<void>>());
      expect(client.log, ['init error: Runtime.InitError']);
    });

    test('a route that the header does not know goes to /invocation/error', () async {
      final client = ScriptedClient([
        v2With(routeKey: r'$default', path: '/bytes', headers: {'x-api-handler-name': 'Bytes'}),
        v2With(routeKey: r'$default', headers: {'x-api-handler-name': 'Nope'}),
      ]);
      await LambdaRuntime(client).serve(init: () => Pass(echoApp()), dispatch: Dispatch.byName('x-api-handler-name'));
      expect(client.log, [
        'next: inv_1',
        startsWith('respond: inv_1 {statusCode: 200'),
        'next: inv_2',
        'error: inv_2 Runtime.InvocationError',
        'next: none',
      ]);
    });
  });
}

final class _Named extends ActionHandler<Map<String, Object?>> {
  const _Named(this.name);

  final String name;

  @override
  Future<Reply> handle(Map<String, Object?> incoming, RequestContext ctx) async => const Reply.noContent();
}
