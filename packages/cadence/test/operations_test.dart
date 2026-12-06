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
      deps: 'deps',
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
    if (incoming == 'rollback') return Reply.fail(NotFound('month', id: incoming));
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
    if (job == 'fail') return Fail(Issues.single(NotFound('month', id: job)));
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

/// The id of the operation in the body of [res].
String _idOf(MkResponse res) => (res.data! as Map<String, Object?>)['id']! as String;

/// Runs one attempt of each queued job of [app], with no job store, and gives the outcomes.
Future<List<JobOutcome?>> _attemptEach(MkApp<String> app) async {
  final runner = app.jobs.runner;
  final outcomes = <JobOutcome?>[];
  for (final job in app.jobs.queued) {
    outcomes.add((await runner.attempt(job)).outcome);
  }
  return outcomes;
}

/// Waits at most 200 ms until the operation [id] in [store] has the [progress].
Future<void> _progressOf(InMemoryOperationStore store, String id, double progress) async {
  for (var i = 0; i < 200 && store.operations[id]!.status.progress != progress; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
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

  group('the handler', () {
    late MkResponse res;
    late String id;
    setUp(() async {
      res = await app.send(MkRequest.post('/exports/2026-11'));
      id = _idOf(res);
    });

    test('answers 202 with the pending status of the operation', () {
      expect(res, hasStatus(202));
      expect(res.data, allOf(containsPair('state', 'pending'), containsPair('name', 'ExportOrders')));
    });

    test('answers with the Location of the status, and Retry-After', () {
      expect(res.headers.first('location'), '/operations/$id');
      expect(res.headers.first('retry-after'), '1');
    });

    test('writes the pending status to the store', () {
      expect(statusOf(id).state, OperationState.pending);
    });
  });

  test('the job writes the progress, then the state succeeded with the location of the result', () async {
    final id = _idOf(await app.send(MkRequest.post('/exports/2026-11')));
    await app.jobs.runUntilSettled();
    final status = statusOf(id);
    expect((status.state, status.progress), (OperationState.succeeded, 1));
    expect(status.location, Uri.parse('/files/orders-2026-11.csv'));
    expect(status.updatedAt.isBefore(status.createdAt), isFalse);
  });

  test('a job that fails gives the state failed with a problem', () async {
    final id = _idOf(await app.send(MkRequest.post('/exports/fail')));
    await app.jobs.runUntilSettled();
    final status = statusOf(id);
    expect(status.state, OperationState.failed);
    expect(OperationStatus.toData(status)['problem'], containsPair('status', 404));
  });

  test('a cancelled job gives the state cancelled with its reason', () async {
    final id = _idOf(await app.send(MkRequest.post('/exports/cancel')));
    await app.jobs.runUntilSettled();
    expect(statusOf(id).state, OperationState.cancelled);
    expect(statusOf(id).message, 'no orders');
  });

  group('an attempt with no job store, for example from SQS', () {
    late String done;
    late String failed;
    late String cancelled;
    late List<JobOutcome?> outcomes;
    setUp(() async {
      done = _idOf(await app.send(MkRequest.post('/exports/2026-11')));
      failed = _idOf(await app.send(MkRequest.post('/exports/fail')));
      cancelled = _idOf(await app.send(MkRequest.post('/exports/2026-10')));
      await app.send(MkRequest(HttpMethod.delete, '/operations/$cancelled'));
      outcomes = await _attemptEach(app);
    });

    test('writes the states of the operations', () {
      expect(
        [statusOf(done).state, statusOf(failed).state, statusOf(cancelled).state],
        [OperationState.succeeded, OperationState.failed, OperationState.cancelled],
      );
      expect(statusOf(done).location, Uri.parse('/files/orders-2026-11.csv'));
    });

    test('gives JobCancelled for the job of a cancelled operation', () {
      expect(outcomes.lastOrNull, isA<JobCancelled>());
    });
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

    Future<String> start(String month) async => _idOf(await app.send(MkRequest.post('/exports/$month')));

    test('expectOperation runs the jobs to the end, and GET gives the status', () async {
      final status = await expectOperation(app, await app.send(MkRequest.post('/exports/2026-11')));
      expect(status.location, Uri.parse('/files/orders-2026-11.csv'));
    });

    test('expectOperation gives the status of a failed operation, with its problem', () async {
      final failed = await expectOperation(
        app,
        await app.send(MkRequest.post('/exports/fail')),
        state: OperationState.failed,
      );
      expect(OperationStatus.toData(failed)['problem'], containsPair('status', 404));
    });

    test('another subject gets 404', () async {
      final id = await start('2026-11');
      auth.next(const MkReply.value(Authenticated(OperationsTest.bob)));
      expect(await app.send(MkRequest.get('/operations/$id')), hasStatus(404));
    });

    test('an unknown id gets 404', () async {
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

    test('DELETE cancels the operation', () async {
      final id = await start('2026-11');
      final cancelled = await app.send(MkRequest(HttpMethod.delete, '/operations/$id'));
      expect(cancelled, allOf(hasStatus(200), hasData(containsPair('state', 'cancelled'))));
    });

    test('the job of a cancelled operation does not run', () async {
      final id = await start('2026-11');
      await app.send(MkRequest(HttpMethod.delete, '/operations/$id'));
      await app.jobs.runUntilSettled();
      expect((statusOf(id).state, statusOf(id).location), (OperationState.cancelled, null));
    });

    test('a second DELETE gives 409', () async {
      final id = await start('2026-11');
      await app.send(MkRequest(HttpMethod.delete, '/operations/$id'));
      expect(await app.send(MkRequest(HttpMethod.delete, '/operations/$id')), hasStatus(409));
    });

    group('a cancel while the job runs', () {
      late String id;
      setUp(() async {
        final gate = Completer<void>();
        watchGate = gate;
        addTearDown(() => watchGate = null);
        id = await start('watch');
        final settled = app.jobs.runUntilSettled();
        await _progressOf(store, id, 0.2);
        expect(statusOf(id).state, OperationState.running);
        expect(await app.send(MkRequest(HttpMethod.delete, '/operations/$id')), hasStatus(200));
        gate.complete();
        await settled;
      });

      test('stays cancelled', () {
        expect((statusOf(id).state, statusOf(id).location), (OperationState.cancelled, null));
      });

      test('the job sees the cancel after its next progress', () {
        expect(watchSawCancel, isTrue);
      });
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
