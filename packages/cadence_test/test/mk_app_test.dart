import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/products_app.dart';
import 'support/purge_app.dart';

/// A route that requires authentication, and consumes a media type with no codec. `App.build` refuses it two times.
///
/// The test app has no unit of work, so the build also gives a warning.
final brokenRoute = Route.of(
  const Endpoint<({String id, int limit})>(
    name: 'BrokenProduct',
    method: HttpMethod.post,
    path: '/broken/:id',
    incoming: RequestContract(name: 'IncomingBroken', read: readProduct),
    authentication: .required,
    consumes: {'text/csv'},
    idempotency: Idempotency.notApplicable(reason: 'a test'),
    responses: {},
  ),
  (deps) => ProductHandler(),
);

/// The message of the failure of [body].
Future<String> failure(Future<void> Function() body) async {
  try {
    await body();
  } on TestFailure catch (failure) {
    return failure.message ?? '';
  }
  fail('the body did not fail the test');
}

/// Logs the name of each request in the dependencies, which are a list.
final class ListInterceptor implements Interceptor<List<String>> {
  const ListInterceptor();

  @override
  Future<RawResponse> intercept(Exchange<List<String>> exchange, Next<List<String>> next) {
    exchange.root.add(exchange.endpoint.name);
    return next(exchange);
  }
}

/// The root of an app whose root is not its dependencies. [log] keeps the name of each request that an interceptor saw.
final class Root {
  Root(this.name);
  final String name;
  final log = <String>[];
}

/// The dependencies of a request of the app with the [Root].
final class Deps {
  Deps(this.root);
  final Root root;
}

/// A unit of work that begins a [FakeUnitOfWork] with the [Deps] of the root, and keeps the name of each root.
final class RootWork implements UnitOfWork<Root, Deps> {
  RootWork({this.unbound});

  final inner = FakeUnitOfWork<Deps>();
  final roots = <String>[];

  @override
  final Deps Function(Root root)? unbound;

  @override
  RetryPolicy get retry => inner.retry;

  @override
  Future<Checked<Work<Deps>>> begin(Root root, {required String requestId, WorkOptions options = const WorkOptions()}) {
    roots.add(root.name);
    return inner.begin(Deps(root), requestId: requestId, options: options);
  }
}

/// Gives the root [tenant] to a request with the header `x-tenant: b`.
final class TenantInterceptor implements Interceptor<Root> {
  const TenantInterceptor(this.tenant);
  final Root tenant;

  @override
  Future<RawResponse> intercept(Exchange<Root> exchange, Next<Root> next) {
    exchange.root.log.add(exchange.endpoint.name);
    return next(exchange.request.header('x-tenant') == 'b' ? exchange.withRoot(tenant) : exchange);
  }
}

/// The route of `GetProduct` for the [Deps].
final depsProductRoute = Route<({String id, int limit}), Deps>.of(productRoute.endpoint, (_) => ProductHandler());

/// Builds an app with the [Root], a [RootWork] and a [TenantInterceptor].
App<Root, Deps> rootApp(RootWork work, {Root? tenant}) => App.build<Root, Deps>(
  routes: [depsProductRoute],
  root: Root('a'),
  work: work,
  workDefaults: const WorkOptions(isolation: .serializable),
  interceptors: [TenantInterceptor(tenant ?? Root('b'))],
  rateLimits: const RateLimits.none(reason: 'a test'),
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
).valueOrNull!;

void main() {
  test('send gives each request to the engine, and reads the response', () async {
    final app = MkApp<Object?>(routes: [productRoute], deps: null);
    final res = await app.send(MkRequest.get('/products/prd_1'));
    expect(res, allOf(hasStatus(200), hasData({'id': 'prd_1', 'name': 'Lamp'}), haltedAt(.toContent)));
    expect(await app.send(MkRequest.get('/products/nope')), hasIssue(code: 'cadence.invalid_format'));
  });

  test('MkApp.of tests the app that the service builds, with its settings and its namespace', () async {
    final built = App.build<Object?, Object?>(
      routes: [productRoute],
      root: null,
      work: const UnitOfWork.none(reason: 'a test'),
      namespace: 'shop',
      rateLimits: const RateLimits.none(reason: 'a test'),
    ).valueOrNull!;
    final app = MkApp.of(built);
    expect(app.app.namespace, 'shop');
    expect(app.app.routes.map((route) => route.endpoint.name), ['GetProduct']);
    expect(app.app.rateLimits.isOff, isTrue);
    expect((await app.send(MkRequest.get('/products/prd_1'))).status, 200);
    expect(await app.send(MkRequest.get('/products/nope')), hasIssue(code: 'shop.invalid_format'));
  });

  test('MkApp.of keeps the options of the work of the app', () async {
    final work = FakeUnitOfWork<Object?>();
    final built = App.build<Object?, Object?>(
      routes: [productRoute],
      root: null,
      work: work,
      workDefaults: const WorkOptions(isolation: .serializable, timeout: Duration(seconds: 3)),
      rateLimits: const RateLimits.none(reason: 'a test'),
    ).valueOrNull!;
    final app = MkApp.of(built);
    expect(app.app.workDefaults, same(built.workDefaults));
    expect((await app.send(MkRequest.get('/products/prd_1'))).status, 200);
    final options = work.works.single.options;
    expect((options.isolation, options.timeout), (Isolation.serializable, const Duration(seconds: 3)));
  });

  test('MkApp.of keeps the limit of the effects of the app', () {
    final built = App.build<Object?, Object?>(
      routes: [productRoute],
      root: null,
      effects: const EffectHandling(maxEffects: 5),
      rateLimits: const RateLimits.none(reason: 'a test'),
    ).valueOrNull!;
    expect(MkApp.of(built).app.maxEffects, 5);
  });

  group('MkApp.of with an app whose root is not its dependencies', () {
    late RootWork work;
    late App<Root, Deps> built;
    late MkApp<Deps> app;
    setUp(() {
      work = RootWork(unbound: Deps.new);
      built = rootApp(work, tenant: Root('b'));
      app = MkApp.of(built);
    });

    test('keeps the root of the app', () {
      expect(app.deps.root, same(built.root));
    });

    test('runs each request with the root of its tenant', () async {
      expect((await app.send(MkRequest.get('/products/prd_1'))).status, 200);
      expect((await app.send(MkRequest.get('/products/prd_1').header('x-tenant', 'b'))).status, 200);
      expect(work.roots, ['a', 'b']);
      expect(built.root.log, ['GetProduct', 'GetProduct']);
    });

    test('keeps the options of the work of the app', () async {
      await app.send(MkRequest.get('/products/prd_1'));
      expect(work.inner.works.map((work) => work.options.isolation), everyElement(Isolation.serializable));
    });
  });

  test('MkApp.of needs an unbound function if the root of the app is not its dependencies', () async {
    final built = rootApp(RootWork());
    expect(await failure(() async => MkApp.of(built)), contains('Give MkApp.of an unbound function that makes a Deps'));
    final app = MkApp.of(built, unbound: Deps.new);
    expect((await app.send(MkRequest.get('/products/prd_1'))).status, 200);
    expect(app.deps.root.name, 'a');
  });

  test('send does the after-response work before it returns', () async {
    final log = <String>[];
    final app = MkApp<List<String>>(
      routes: [purgeRoute],
      deps: log,
      work: const UnitOfWork.none(reason: 'a test of the effects'),
      effects: EffectHandling(registry: purgeEffects),
    );
    expect(await app.send(MkRequest.get('/purge/home')), hasStatus(204));
    expect(log, ['handle home', 'purge home']);
  });

  group('in the deferred mode', () {
    late List<String> log;
    late MkApp<List<String>> app;
    setUp(() async {
      log = <String>[];
      app = MkApp<List<String>>(
        routes: [purgeRoute],
        deps: log,
        work: const UnitOfWork.none(reason: 'a test of the effects'),
        effects: EffectHandling(registry: purgeEffects),
        afterResponse: .deferred,
      );
      expect(await app.send(MkRequest.get('/purge/home')), hasStatus(204));
      expect(await app.send(MkRequest.get('/purge/about')), hasStatus(204));
    });

    test('send returns first, and the work waits', () {
      expect(log, ['handle home', 'handle about']);
      expect(app.pending, 2);
    });

    test('settle runs the work in the sequence of the requests', () async {
      await app.settle();
      expect(log, ['handle home', 'handle about', 'purge home', 'purge about']);
      expect(app.pending, 0);
    });

    test('a second settle does nothing', () async {
      await app.settle();
      await app.settle();
      expect(log, hasLength(4));
    });
  });

  test('in the default mode, no work waits, and settle does nothing', () async {
    final log = <String>[];
    final app = MkApp<List<String>>(
      routes: [purgeRoute],
      deps: log,
      work: const UnitOfWork.none(reason: 'a test of the effects'),
      effects: EffectHandling(registry: purgeEffects),
    );
    await app.send(MkRequest.get('/purge/home'));
    expect((app.afterResponse, app.pending), (AfterResponseMode.beforeSendReturns, 0));
    await app.settle();
    expect(log, ['handle home', 'purge home']);
  });

  test('each request gets the next request id', () async {
    final app = MkApp<Object?>(routes: [productRoute], deps: null);
    final ids = [
      (await app.send(MkRequest.get('/products/prd_1'))).trace.requestId,
      (await app.send(MkRequest.get('/products/prd_1'))).trace.requestId,
      (await app.send(MkRequest.get('/products/prd_1'))).trace.requestId,
    ];
    expect(ids, ['req_1', 'req_2', 'req_3']);
  });

  test('if App.build fails, the test fails and the message lists every issue', () async {
    final message = await failure(() async => MkApp<Object?>(routes: [productRoute, brokenRoute], deps: null));
    expect(message, contains('App.build failed with 3 issue(s)'));
    expect(message, contains('cadence.required at /settings/work'));
    expect(message, contains('cadence.authentication_required at /routes/BrokenProduct'));
    expect(message, contains('cadence.unsupported_media_type at /routes/BrokenProduct'));
    expect(message, contains('but no codec of the app decodes it'));
  });

  test('the security settings go to App.build, and the default is strict', () async {
    expect(MkApp<Object?>(routes: [productRoute], deps: null).app.security.relaxed, isFalse);
    final local = MkApp<Object?>(
      routes: [productRoute],
      deps: null,
      security: const SecurityPolicy.relaxed(environment: .local),
    );
    expect(local.app.security.relaxed, isTrue);
    final message = await failure(
      () async => MkApp<Object?>(
        routes: [productRoute],
        deps: null,
        security: const SecurityPolicy.relaxed(),
      ),
    );
    expect(message, contains('cadence.inconsistent at /settings/security'));
  });

  test('if the Data of a request does not encode, the test fails', () async {
    final app = MkApp<Object?>(routes: [productRoute], deps: null);
    final message = await failure(
      () => app.send(MkRequest.post('/products', data: {'a': 1}).contentType('text/csv')),
    );
    expect(message, contains('MkRequest(POST /products) does not encode'));
    expect(message, contains('cadence.unsupported_media_type'));
  });

  test('the logs of the app go to logs, and are not printed', () async {
    final app = MkApp<Object?>(routes: [productRoute], deps: null);
    await app.send(MkRequest.get('/products/prd_404'));
    expect(app.logs.single.line, contains('"status":404'));
  });

  test('the dependencies are the root, and the interceptors get them', () async {
    final names = <String>[];
    final app = MkApp<List<String>>(
      routes: [Route.of(productRoute.endpoint, (List<String> deps) => ProductHandler())],
      deps: names,
      interceptors: const [ListInterceptor()],
    );
    await app.send(MkRequest.get('/products/prd_1'));
    expect(app.deps, same(names));
    expect(names, ['GetProduct']);
  });

  test('a unit of work and a commit policy go to App.build', () async {
    final log = <String>[];
    final work = TransactionUnitOfWork<Object?, Object?, int>(
      begin: (root, _) async => const Pass(1),
      bind: (root, tx, work) => root,
      commit: (tx) async {
        log.add('commit');
        return Checked.ok;
      },
      rollback: (tx) async {
        log.add('rollback');
        return Checked.ok;
      },
    );
    final app = MkApp<Object?>(routes: [productRoute], deps: null, work: work, commitWhen: Commit.always());
    await app.send(MkRequest.get('/products/prd_404'));
    expect(log, ['commit']);
  });

  test('with an outbox route, the default outbox is a FakeOutboxStore, and the default work is a fake', () async {
    final app = MkApp<List<String>>(
      routes: [purgeRoute],
      deps: [],
      effects: EffectHandling(
        registry: EffectRegistry<List<String>>([
          EffectRoute.outbox<Purged, List<String>>(
            const Contract<Purged>(name: 'Purged', schema: ObjectRule(_readPurged), toData: _pathOf),
            handle: (_, _, _) async => Checked.ok,
          ),
        ]),
      ),
    );
    expect(await app.send(MkRequest.get('/purge/lamp')), hasStatus(204));
    final outbox = app.outbox! as FakeOutboxStore;
    expect(outbox.pending.single.envelope.data, {'path': 'lamp'});
  });
}

Object? _pathOf(Purged purged) => {'path': purged.path};

Checked<Purged> _readPurged(ObjectReader f) {
  final path = f.required('path', const TextRule());
  return f.build(() => Purged(path.value));
}
