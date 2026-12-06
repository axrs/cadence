import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// The root of the app: the databases of each tenant, and the database to use.
typedef Root = ({Map<String, String> databases, String database});

/// The dependencies of a request: the database that the handler uses.
typedef Deps = ({String database});

Checked<String> readNothing(RequestReader r) => r.build(() => '');

/// Answers with the database of its dependencies in the header `x-database`.
final class DatabaseHandler extends ActionHandler<String> {
  DatabaseHandler(this.deps);
  final Deps deps;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async =>
      Reply.noContent(headers: Headers.of({'x-database': deps.database}));
}

/// Chooses the database of the tenant in the header `x-tenant`. An unknown tenant gets `404`, with no handler.
final class TenantInterceptor implements Interceptor<Root> {
  const TenantInterceptor();

  @override
  Future<RawResponse> intercept(Exchange<Root> exchange, Next<Root> next) {
    final tenant = exchange.request.header('x-tenant');
    final database = exchange.root.databases[tenant];
    if (database == null) return Future.value(const RawResponse(status: 404));
    exchange.trace.note('tenant', tenant);
    return next(exchange.withRoot((databases: exchange.root.databases, database: database)));
  }
}

/// Records the calls in [log], and adds its name to the header `x-chain` of the response.
final class NamedInterceptor implements Interceptor<Root> {
  NamedInterceptor(this.name, this.log);
  final String name;
  final List<String> log;

  @override
  Future<RawResponse> intercept(Exchange<Root> exchange, Next<Root> next) async {
    log.add('$name before ${exchange.endpoint.name}');
    final response = await next(exchange);
    log.add('$name after ${response.status}');
    return RawResponse(status: response.status, headers: response.headers.add('x-chain', name), body: response.body);
  }
}

final class TwiceInterceptor implements Interceptor<Root> {
  @override
  Future<RawResponse> intercept(Exchange<Root> exchange, Next<Root> next) async {
    await next(exchange);
    return next(exchange);
  }
}

final class StatusInterceptor implements Interceptor<Root> {
  @override
  Future<RawResponse> intercept(Exchange<Root> exchange, Next<Root> next) async {
    final response = await next(exchange);
    return RawResponse(status: 299, headers: response.headers);
  }
}

const Root root = (databases: {'acme': 'db_acme', 'globex': 'db_globex'}, database: 'db_default');

App<Root, Deps> app(List<Interceptor<Root>> interceptors) => App.build<Root, Deps>(
  routes: [
    const Route.of(
      Endpoint<String>(
        name: 'GetOrders',
        method: HttpMethod.get,
        path: '/orders/:orderId',
        incoming: RequestContract<String>(name: 'IncomingGetOrders', read: readNothing),
        authentication: .none,
        responses: {},
      ),
      DatabaseHandler.new,
    ),
  ],
  root: root,
  unbound: (root) => (database: root.database),
  interceptors: interceptors,
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
).valueOrNull!;

RawRequest get(String path, {String? tenant}) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse(path),
  headers: tenant == null ? const Headers.empty() : Headers.of({'x-tenant': tenant}),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

void main() {
  test('with no interceptors, the handler gets the dependencies of the root', () async {
    final response = await app(const []).call(get('/orders/1'));
    expect(response.headers.first('x-database'), 'db_default');
  });

  test('withRoot gives the root of the tenant to the dependencies of the request', () async {
    final tenants = app(const [TenantInterceptor()]);
    expect((await tenants(get('/orders/1', tenant: 'acme'))).headers.first('x-database'), 'db_acme');
    expect((await tenants(get('/orders/1', tenant: 'globex'))).headers.first('x-database'), 'db_globex');
  });

  test('an interceptor that does not call next gives the response, and the trace ends at intercepted', () async {
    final handled = await app(const [TenantInterceptor()]).handle(get('/orders/1', tenant: 'unknown'));
    expect((handled.response.status, handled.response.headers.first('x-database')), (404, null));
    expect((handled.trace.terminalNode, handled.trace.status), (Node.intercepted, 404));
    final step = handled.trace.steps.whereType<InterceptorRan>().single;
    expect((step.name, step.calledNext, step.swappedRoot), ('TenantInterceptor', false, false));
  });

  test('the first interceptor is the outer one', () async {
    final log = <String>[];
    final handled = await app([
      NamedInterceptor('outer', log),
      NamedInterceptor('inner', log),
    ]).handle(get('/orders/1'));
    expect(log, ['outer before GetOrders', 'inner before GetOrders', 'inner after 204', 'outer after 204']);
    expect(handled.response.headers.values('x-chain'), ['inner', 'outer']);
    expect(handled.trace.terminalNode, Node.toContent);
  });

  group('the trace', () {
    late Handled handled;
    late List<InterceptorRan> steps;
    setUp(() async {
      handled = await app([const TenantInterceptor(), NamedInterceptor('named', [])]).handle(
        get('/orders/1', tenant: 'acme'),
      );
      steps = handled.trace.steps.whereType<InterceptorRan>().toList();
    });

    test('has a step for each interceptor, with the swap of the root', () {
      expect(steps.map((step) => (step.name, step.swappedRoot, step.calledNext)), [
        ('NamedInterceptor', false, true),
        ('TenantInterceptor', true, true),
      ]);
    });

    test('gives the time of the outer interceptor, with the time of the inner one', () {
      expect(steps.last.took, greaterThanOrEqualTo(steps.first.took));
    });

    test('has the type interceptor in the Data of a step', () {
      expect(steps.first.toData()['type'], 'interceptor');
    });

    test('has the notes of an interceptor', () {
      expect(handled.trace.steps.whereType<NoteRecorded>().map((note) => note.key), contains('tenant'));
    });
  });

  test('interceptors run only for a request with a route', () async {
    final log = <String>[];
    final response = await app([NamedInterceptor('named', log)]).call(get('/missing'));
    expect(response.status, 404);
    expect(log, isEmpty);
  });

  test('an interceptor that changes the status changes the status of the trace', () async {
    final handled = await app([StatusInterceptor()]).handle(get('/orders/1'));
    expect((handled.response.status, handled.trace.status, handled.trace.terminalNode), (299, 299, Node.toContent));
  });

  test('a second call of next gives a 500 at the safety net', () async {
    final handled = await app([TwiceInterceptor()]).handle(get('/orders/1'));
    expect((handled.response.status, handled.trace.terminalNode), (500, Node.safetyNet));
  });
}
