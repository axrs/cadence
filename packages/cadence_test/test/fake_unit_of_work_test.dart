import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// The dependencies of the test app: one recording mock of a store.
final class Deps {
  final products = MkQueue<String, Checked<String>>(name: 'products');

  /// The results of the store calls that a handler did not await.
  final late = <Checked<String>>[];
}

Checked<String> readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

/// Finds the product. The id `leak` also finds it after the request, and does not await that call.
final class ProductHandler extends ActionHandler<String> {
  ProductHandler(this.deps);
  final Deps deps;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    final found = await deps.products.reply(incoming);
    if (incoming == 'leak') {
      // The test checks that this late call is refused. Thus the future is not awaited.
      // ignore: discarded_futures
      Future<void>.delayed(
        const Duration(milliseconds: 5),
        () async => deps.late.add(await deps.products.reply('late')),
      );
    }
    return switch (found) {
      Pass() => const Reply.noContent(),
      Fail() => Reply.fail(NotFound('product', id: incoming)),
    };
  }
}

const route = Route.of(
  Endpoint<String>(
    name: 'GetProduct',
    method: HttpMethod.get,
    path: '/products/:id',
    incoming: RequestContract<String>(name: 'IncomingGetProduct', read: readId),
    authentication: .none,
    responses: {204: ResponseSpec.empty()},
    issues: {NotFound.info},
  ),
  ProductHandler.new,
);

void main() {
  late Deps deps;
  late FakeUnitOfWork<Deps> work;
  late MkApp<Deps> app;

  setUp(() {
    deps = Deps();
    work = FakeUnitOfWork<Deps>();
    app = MkApp(routes: [route], deps: deps, work: work);
  });

  group('a request that passes and a request with a problem', () {
    setUp(() async {
      deps.products
        ..next(MkReply.pass('Lamp'))
        ..next(MkReply.fail(const NotFound('product', id: 'p2')));
      expect(await app.send(MkRequest.get('/products/p1')), hasStatus(204));
      expect(await app.send(MkRequest.get('/products/p2')), hasStatus(404));
    });

    test('each begin one work, which commits below 400 and rolls back for a problem', () {
      expect(work.log, ['begin#1', 'commit#1', 'begin#2', 'rollback#2']);
      expect(work.works.map((w) => w.id), ['req_1', 'req_2']);
    });

    test('use each work and each answer', () {
      expect(work.verify(), isPass());
      expect(deps.products, allAnswersUsed);
    });
  });

  test('sendConcurrently interleaves the requests, and each request has its own work', () async {
    deps.products.next(const MkReply.later(Duration(milliseconds: 5), Pass('Lamp')), count: 2);
    final responses = await app.sendConcurrently([MkRequest.get('/products/p1'), MkRequest.get('/products/p2')]);
    expect(responses, everyElement(hasStatus(204)));
    expect(work.log.take(2), ['begin#1', 'begin#2']);
    expect(work.log, unorderedEquals(['begin#1', 'begin#2', 'commit#1', 'commit#2']));
    expect(work.works.map((w) => w.id), ['req_1', 'req_2']);
    expect(work.verify(), isPass());
  });

  test('each work keeps the options that the engine gave to begin', () async {
    deps.products.next(MkReply.pass('Lamp'));
    await app.send(MkRequest.get('/products/p1'));
    final options = work.works.single.options;
    expect((options.scope, options.readOnly), (WorkScope.request, true));
    // The deadline of the request limits the time of the work.
    expect(options.timeout, lessThanOrEqualTo(const Duration(seconds: 30)));
  });

  test('the request dependencies are the root dependencies', () async {
    deps.products.next(MkReply.pass('Lamp'));
    await app.send(MkRequest.get('/products/p1'));
    expect(work.works.single.deps, same(deps));
    expect(work.unbound(deps), same(deps));
  });

  test('failNextBegin gives a 503 for the next request only', () async {
    work.failNextBegin();
    deps.products.next(MkReply.pass('Lamp'));
    expect(await app.send(MkRequest.get('/products/p1')), hasStatus(503));
    expect(await app.send(MkRequest.get('/products/p1')), hasStatus(204));
    expect(work.log, ['begin failed', 'begin#1', 'commit#1']);
  });

  test('failNextCommit gives a 500 at settle', () async {
    work.failNextCommit();
    deps.products.next(MkReply.pass('Lamp'));
    final res = await app.send(MkRequest.get('/products/p1'));
    expect(res, allOf(hasStatus(500), haltedAt(.settle)));
    expect(work.log, ['begin#1', 'commit#1 failed']);
    expect(work.verify(), isPass());
  });

  test('failNextCommitAsRetryable runs the whole request again, and one attempt commits', () async {
    work.failNextCommitAsRetryable();
    deps.products.next(MkReply.pass('Lamp'), count: 2);
    final res = await app.send(MkRequest.get('/products/p1'));
    expect(res, hasStatus(204));
    expect(res.trace.attempts, 2);
    expect(work.log, ['begin#1', 'commit#1 failed', 'begin#2', 'commit#2']);
    expect(work.verify(), isPass());
    expect(deps.products, allAnswersUsed);
  });

  test('when the attempts run out, the response is 409 with Retry-After', () async {
    work = FakeUnitOfWork<Deps>();
    app = MkApp(routes: [route], deps: deps, work: work, strict: false);
    work.failNextCommitAsRetryable(count: 3);
    deps.products.next(MkReply.pass('Lamp'), count: null);
    final res = await app.send(MkRequest.get('/products/p1'));
    expect(res, allOf(hasStatus(409), haltedAt(.settle), hasHeader('Retry-After', ['1'])));
    expect(res, hasIssue(code: 'cadence.conflict', params: {'reason': 'concurrent_update'}));
    expect(work.log.where((line) => line.startsWith('begin')), hasLength(3));
  });

  test('a store call after the work closed is refused with StoreCalledOutsideWork, and verify lists it', () async {
    deps.products.next(MkReply.pass('Lamp'), count: null);
    expect(await app.send(MkRequest.get('/products/leak')), hasStatus(204));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final refused = deps.late.single.issuesOrNull!.single.kind;
    expect(refused, isA<StoreCalledOutsideWork>());
    expect(refused.params, {'store': 'products', 'call': 'late', 'workId': 'req_1'});
    expect(deps.products.describe(), contains('OUTSIDE WORK req_1'));
    expect(work.verify(), isFail(hasOnlyIssues([hasIssue(code: 'cadence_test.store_called_outside_work')])));
  });

  test('a queue that throws for no match also throws for a call outside the work', () async {
    final queue = MkQueue<String, String>(onNoMatch: .throwStateError)..next(const MkReply.value('a'));
    final closed = (await work.begin(deps, requestId: 'req_9')).valueOrNull!;
    await closed.rollback();
    await expectLater(Work.runIn(closed, () => queue.reply('x')), throwsStateError);
    expect(queue.unused, 1);
  });

  test('a store call with no work in the zone is not checked', () async {
    deps.products.next(MkReply.pass('Lamp'));
    expect(await deps.products.reply('p1'), isPass('Lamp'));
  });

  test('verify lists a work that did not settle, and a second settle is refused', () async {
    final open = (await work.begin(deps, requestId: 'req_1')).valueOrNull!;
    expect(
      work.verify(),
      isFail(hasIssue(code: 'cadence_test.work_not_settled', params: containsPair('state', 'open'))),
    );
    await open.commit();
    expect(await open.rollback(), isFail(hasIssue(kind: isA<WorkClosed>())));
    expect(work.log, ['begin#1', 'commit#1', 'rollback#1 refused']);
    expect(work.verify(), isPass());
  });
}
