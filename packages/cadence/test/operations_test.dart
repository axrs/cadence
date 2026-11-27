import 'dart:async';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// The job and the endpoint of the tests.
abstract final class OperationsTest {
  /// The contract of the month of an export.
  static const month = Contract<String>(name: 'IncomingMonth', schema: TextRule(minLength: 1), toData: _same);

  static String _same(String value) => value;

  /// Exports the orders of a month. The month changes what it does:
  ///
  /// - `fail`: gives a `NotFound`, which does not retry.
  /// - `cancel`: cancels the job.
  /// - Else: tells the progress, and gives the location of the file.
  static final export = Job<String, String>(
    name: 'ExportOrders',
    incoming: month,
    create: (_) => const ExportHandler(),
  );

  /// `POST /exports/:month`: starts the export. `rollback` starts it, and then fails.
  static const startExport = Endpoint.post(
    '/exports/:month',
    name: 'StartExport',
    incoming: RequestContract(name: 'IncomingStartExport', read: _readMonth),
    authentication: .optional,
    idempotency: Idempotency.notApplicable(reason: 'a test'),
    responses: {202: ResponseSpec.of(OperationStatus.contract)},
    issues: {NotFound.info},
  );

  static Checked<String> _readMonth(RequestReader r) {
    final value = r.path('month', const TextRule());
    return r.build(() => value.value);
  }

  /// Makes an app with the [operations] store, the status resource and the [authenticator].
  static MkApp<String> appWith(OperationStore? operations, {Authenticator<String>? authenticator, MkClock? clock}) {
    final status = Operations<String>(
      store: (_) => operations ?? InMemoryOperationStore(),
      cancellable: true,
      clock: clock ?? MkClock(DateTime.utc(2026)),
    );
    return .new(
      routes: [Route.of(startExport, (_) => const StartExportHandler()), ...status.routes],
      dependencies: 'deps',
      jobs: Jobs(registry: JobRegistry([export])),
      operations: operations,
      authenticator: authenticator,
      clock: clock,
    );
  }

  /// The identity of another caller.
  static const bob = Identity(subject: 'usr_bob', issuer: 'mk', kind: .user);
}

/// Starts the export.
final class StartExportHandler extends ActionHandler<String> {
  const StartExportHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    final operation = ctx.effects.startOperation(OperationsTest.export, incoming);
    if (incoming == 'rollback') return Reply.fail(NotFound('month', incoming));
    return Reply.operation(operation);
  }
}

/// The job `watch` waits for this gate, so that a test can cancel the operation while the job runs.
Completer<void>? watchGate;

/// The value of `ctx.cancelled` that the job `watch` saw after its last progress.
bool? watchSawCancel;

/// Runs the export.
final class ExportHandler extends JobHandler<String> {
  const ExportHandler();

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async {
    if (job == 'fail') return Fail(Issues.single(NotFound('month', job)));
    if (job == 'cancel') return const Pass(JobOutcome.cancelled(reason: 'no orders'));
    if (job == 'watch') return _watch(ctx);
    await ctx.progress(0.5, message: 'half of the orders');
    return Pass(JobOutcome.done(location: Uri.parse('/files/orders-$job.csv')));
  }

  /// Tells a progress, waits for [watchGate], tells a progress again, and records whether the job saw a cancel.
  static Future<Checked<JobOutcome>> _watch(JobContext ctx) async {
    await ctx.progress(0.2);
    await watchGate?.future;
    await ctx.progress(0.6);
    for (var i = 0; i < 100 && !ctx.cancelled; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    watchSawCancel = ctx.cancelled;
    return Pass(JobOutcome.done(location: Uri.parse('/files/orders-watch.csv')));
  }
}

/// An [InMemoryOperationStore] in the conformance suite.
final class InMemoryOperationStoreUnderTest implements OperationStoreUnderTest {
  @override
  final OperationStore store = InMemoryOperationStore();

  @override
  Future<void> close() => .value();
}

void main() {
  runOperationStoreConformance('InMemoryOperationStore', () async => InMemoryOperationStoreUnderTest());

  late InMemoryOperationStore store;
  late MkApp<String> app;

  setUp(() {
    store = InMemoryOperationStore();
    app = OperationsTest.appWith(store);
  });

  OperationStatus statusOf(String id) => store.operations[id]!.status;

  test('the handler answers 202 with the pending status, its Location and Retry-After', () async {
    final res = await app.send(MkRequest.post('/exports/2026-11'));
    expect(res, hasStatus(202));
    final data = res.data! as Map<String, Object?>;
    final id = data['id']! as String;
    expect(data, containsPair('state', 'pending'));
    expect(data, containsPair('name', 'ExportOrders'));
    expect(res.headers.first('location'), '/operations/$id');
    expect(res.headers.first('retry-after'), '1');
    expect(statusOf(id).state, OperationState.pending);
  });

  test('the job writes the progress, then the state succeeded with the location of the result', () async {
    final id = ((await app.send(MkRequest.post('/exports/2026-11'))).data! as Map<String, Object?>)['id']! as String;
    await app.jobs.runUntilSettled();
    final status = statusOf(id);
    expect(status.state, OperationState.succeeded);
    expect(status.location, Uri.parse('/files/orders-2026-11.csv'));
    expect(status.progress, 1);
    expect(status.updatedAt.isAfter(status.createdAt) || status.updatedAt == status.createdAt, isTrue);
  });

  test('a job that fails gives the state failed with a problem', () async {
    final id = ((await app.send(MkRequest.post('/exports/fail'))).data! as Map<String, Object?>)['id']! as String;
    await app.jobs.runUntilSettled();
    final status = statusOf(id);
    expect(status.state, OperationState.failed);
    expect(OperationStatus.toData(status)['problem'], containsPair('status', 404));
  });

  test('a cancelled job gives the state cancelled with its reason', () async {
    final id = ((await app.send(MkRequest.post('/exports/cancel'))).data! as Map<String, Object?>)['id']! as String;
    await app.jobs.runUntilSettled();
    expect(statusOf(id).state, OperationState.cancelled);
    expect(statusOf(id).message, 'no orders');
  });

  test('an attempt with no job store, for example from SQS, writes the states of the operation', () async {
    Future<String> start(String month) async =>
        ((await app.send(MkRequest.post('/exports/$month'))).data! as Map<String, Object?>)['id']! as String;
    final done = await start('2026-11');
    final failed = await start('fail');
    final cancelled = await start('2026-10');
    await app.send(MkRequest(HttpMethod.delete, '/operations/$cancelled'));
    final runner = app.jobs.runner;
    final outcomes = [for (final job in app.jobs.queued) (await runner.attempt(job)).outcome];
    expect(outcomes.lastOrNull, isA<JobCancelled>());
    expect(
      [statusOf(done).state, statusOf(failed).state, statusOf(cancelled).state],
      [OperationState.succeeded, OperationState.failed, OperationState.cancelled],
    );
    expect(statusOf(done).location, Uri.parse('/files/orders-2026-11.csv'));
  });

  test('if the request rolls back, the operation does not exist', () async {
    expect(await app.send(MkRequest.post('/exports/rollback')), hasStatus(404));
    expect(store.operations, isEmpty);
  });

  test('if the app has no store of the operations, the request fails with 500', () async {
    final res = await OperationsTest.appWith(null).send(MkRequest.post('/exports/2026-11'));
    expect(res, hasStatus(500));
  });

  test('the status contract reads its own Data again', () {
    final pending = OperationStatus.pending('op_1', 'ExportOrders', DateTime.utc(2026));
    final problem = Problem.toData(Issues.single(const NotFound('month')));
    final status = pending.to(.failed, DateTime.utc(2026, 1, 2), failure: problem);
    final data = OperationStatus.toData(status);
    expect(OperationStatus.toData(OperationStatus.contract.parse(data).valueOrNull!), data);
  });

  group('the status resource', () {
    late MkAuthenticator<String> auth;
    late MkClock clock;

    setUp(() {
      auth = MkAuthenticator.as('ana', subject: 'usr_ana');
      clock = MkClock(DateTime.utc(2026));
      app = OperationsTest.appWith(store, authenticator: auth, clock: clock);
    });

    Future<String> start(String month) async =>
        ((await app.send(MkRequest.post('/exports/$month'))).data! as Map<String, Object?>)['id']! as String;

    test('GET gives the status, and expectOperation runs the jobs to the end', () async {
      final status = await expectOperation(app, await app.send(MkRequest.post('/exports/2026-11')));
      expect(status.location, Uri.parse('/files/orders-2026-11.csv'));
      final failed = await expectOperation(
        app,
        await app.send(MkRequest.post('/exports/fail')),
        state: OperationState.failed,
      );
      expect(OperationStatus.toData(failed)['problem'], containsPair('status', 404));
    });

    test('another subject, and an unknown id, get 404', () async {
      final id = await start('2026-11');
      auth.next(const MkReply.value(Authenticated(OperationsTest.bob)));
      expect(await app.send(MkRequest.get('/operations/$id')), hasStatus(404));
      expect(await app.send(MkRequest.get('/operations/op_unknown')), hasStatus(404));
    });

    test('the same subject of another issuer gets 404', () async {
      final id = await start('2026-11');
      auth.next(
        const MkReply.value(Authenticated(Identity(subject: 'usr_ana', issuer: 'other', kind: .user))),
      );
      expect(await app.send(MkRequest.get('/operations/$id')), hasStatus(404));
      expect(await app.send(MkRequest.get('/operations/$id')), hasStatus(200), reason: 'the issuer mk');
    });

    test('DELETE cancels the operation, its job does not run, and a second DELETE gives 409', () async {
      final id = await start('2026-11');
      final cancelled = await app.send(MkRequest(HttpMethod.delete, '/operations/$id'));
      expect(cancelled, allOf(hasStatus(200), hasData(containsPair('state', 'cancelled'))));
      await app.jobs.runUntilSettled();
      expect(statusOf(id).location, isNull);
      expect(statusOf(id).state, OperationState.cancelled);
      expect(await app.send(MkRequest(HttpMethod.delete, '/operations/$id')), hasStatus(409));
    });

    test('a cancel while the job runs stays cancelled, and the job sees it after its next progress', () async {
      final gate = Completer<void>();
      watchGate = gate;
      addTearDown(() => watchGate = null);
      final id = await start('watch');
      final settled = app.jobs.runUntilSettled();
      for (var i = 0; i < 200 && statusOf(id).progress != 0.2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect(statusOf(id).state, OperationState.running);
      expect(await app.send(MkRequest(HttpMethod.delete, '/operations/$id')), hasStatus(200));
      gate.complete();
      await settled;
      expect(watchSawCancel, isTrue);
      expect(statusOf(id).state, OperationState.cancelled);
      expect(statusOf(id).location, isNull);
    });

    test('a finished operation is visible until purge removes it', () async {
      final id = await start('2026-11');
      await app.jobs.runUntilSettled();
      clock.advance(const Duration(days: 30));
      expect(await app.send(MkRequest.get('/operations/$id')), hasStatus(200));
      expect((await store.purge(before: clock.now())).valueOrNull, 1);
      expect(await app.send(MkRequest.get('/operations/$id')), hasStatus(404));
    });
  });
}
