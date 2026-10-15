import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:test/test.dart';

import 'alb_format_test.dart' show albEvent;
import 'api_gateway_v1_format_test.dart' show v1Event;
import 'api_gateway_v2_format_test.dart' show invocation, v2Event;

RawRequest decode(Map<String, Object?> event) {
  final format = EventFormats.auto().of(event)!;
  return (format.decode(event, invocation) as Pass<RawRequest>).value;
}

final class _Ok extends ActionHandler<Object?> {
  _Ok(Object? _);

  @override
  Future<Reply> handle(Object? incoming, RequestContext ctx) async => const Reply.noContent();
}

/// An app with one route, `GET /echo/:name`, and a limit of one request for each client IP.
App<Object?, Object?> limitedApp() => App.build<Object?, Object?>(
  routes: [
    Route<Object?, Object?>.of(
      Endpoint<Object?>(
        name: 'Echo',
        method: HttpMethod.get,
        path: '/echo/:name',
        incoming: RequestContract<Object?>(name: 'IncomingEcho', read: (r) => r.build(() => null)),
        authentication: Authentication.none,
        responses: const {204: ResponseSpec.empty()},
      ),
      _Ok.new,
    ),
  ],
  root: null,
  work: const UnitOfWork.none(reason: 'a test of the client IP'),
  rateLimits: RateLimits(
    defaults: const [RateLimit.perIp(1, per: Duration(minutes: 1), name: 'per-ip')],
    store: InMemoryRateLimitStore(),
  ),
  observability: Observability(logs: LogPolicy.json(write: (_) {}, summary: false)),
).valueOrNull!;

Map<String, Object?> withIp(Map<String, Object?> event, String ip) {
  final context = event['requestContext']! as Map<String, Object?>;
  if (context['http'] case final Map<String, Object?> http) http['sourceIp'] = ip;
  if (context['identity'] case final Map<String, Object?> identity) identity['sourceIp'] = ip;
  return event;
}

void main() {
  group('API Gateway', () {
    test('v2 and v1 give the source IP of the request context and an HTTPS URI with the domain', () {
      final v2 = decode(v2Event());
      expect(v2.meta.clientIp, '192.0.2.1');
      expect(v2.uri.scheme, 'https');
      expect(v2.uri.host, 'id.execute-api.us-east-1.amazonaws.com');
      expect(v2.uri.path, '/echo/ann');
      expect(v2.uri.query, 'q=1');
      final v1 = decode(v1Event());
      expect(v1.meta.clientIp, '192.0.2.1');
      expect('${v1.uri}', 'https://id.execute-api.us-east-1.amazonaws.com/prod/echo/ann?q=1');
      expect(v1.routePath, '/echo/ann');
    });

    test('a header of the client does not change the IP', () {
      final event = v2Event(headers: {'x-forwarded-for': '203.0.113.9'});
      expect(decode(event).meta.clientIp, '192.0.2.1');
    });
  });

  group('ALB', () {
    test('takes the scheme and the client IP from the last values that the load balancer added', () {
      final request = decode(
        albEvent(
          many: true,
          headers: {
            'host': ['shop.example'],
            'x-forwarded-for': ['203.0.113.9, 198.51.100.7'],
            'x-forwarded-proto': ['https'],
          },
        ),
      );
      expect(request.meta.clientIp, '198.51.100.7');
      expect('${request.uri}', 'https://shop.example/echo/ann?q=1');
    });

    test('a listener with plain HTTP gives an http URI', () {
      final request = decode(
        albEvent(
          headers: {
            'host': ['shop.example'],
            'x-forwarded-proto': ['http'],
          },
        ),
      );
      expect(request.uri.scheme, 'http');
      expect(request.meta.clientIp, isNull);
    });
  });

  group('through the app', () {
    Future<Map<String, Object?>> answer(App<Object?, Object?> app, Map<String, Object?> event) async =>
        ((await LambdaRuntime.answer(
                      app,
                      EventFormats.auto(),
                      Invocation(requestId: 'inv_1', deadline: DateTime.utc(2030), functionArn: 'arn', payload: event),
                    ))
                    as Pass<LambdaReply>)
                .value
                .payload!
            as Map<String, Object?>;

    test('an API Gateway response has Strict-Transport-Security', () async {
      final payload = await answer(limitedApp(), v2Event(query: ''));
      expect(payload['statusCode'], 204);
      expect((payload['headers']! as Map<String, Object?>).keys, contains('strict-transport-security'));
    });

    test('the rate limit of each client IP counts by the source IP of the request context', () async {
      final app = limitedApp();
      expect((await answer(app, withIp(v2Event(query: ''), '198.51.100.1')))['statusCode'], 204);
      expect((await answer(app, withIp(v2Event(query: ''), '198.51.100.1')))['statusCode'], 429);
      expect((await answer(app, withIp(v1Event(query: null, multiQuery: null), '198.51.100.2')))['statusCode'], 204);
    });
  });
}
