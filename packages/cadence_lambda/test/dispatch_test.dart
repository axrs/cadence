import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:test/test.dart';

import 'alb_format_test.dart' show albEvent;
import 'api_gateway_v1_format_test.dart' show v1Event;
import 'api_gateway_v2_format_test.dart' show echoApp, v2Event;
import 'lambda_runtime_test.dart' show ScriptedClient;

/// Answers the [event] with the app of [dispatch], and gives the status of the response.
Future<Object?> statusOf(Dispatch dispatch, Map<String, Object?> event) async {
  final app = echoApp();
  final dispatcher = (dispatch.prepare(app) as Pass<Dispatcher>).value;
  final reply = await LambdaRuntime.answer(
    app,
    EventFormats.auto(),
    Invocation(requestId: 'inv_1', deadline: DateTime.utc(2030), functionArn: 'arn:test', payload: event),
    dispatcher: dispatcher,
  );
  return switch (reply) {
    Pass(:final value) => (value.payload! as Map<String, Object?>)['statusCode'],
    Fail(:final issues) => issues,
  };
}

Map<String, Object?> v2With({required String routeKey, String path = '/echo/ann', Map<String, Object?>? headers}) =>
    v2Event(path: path, query: '', headers: headers ?? const {})..['routeKey'] = routeKey;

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
