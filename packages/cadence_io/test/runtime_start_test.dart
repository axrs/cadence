import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_io/cadence_io.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// An authenticator that trusts the claims of a gateway, as `GatewayClaimsAuthenticator` of Lambda does.
final class _Trusting implements Authenticator<String>, TrustsGateway {
  const _Trusting();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, String dependencies) async => const Anonymous();
}

Object? _same(String value) => value;

const _text = Contract<String>(name: 'Note', schema: TextRule(), toData: _same);

final class _NoteJob extends JobHandler<String> {
  const _NoteJob();

  @override
  Future<Checked<JobOutcome>> run(String job, JobContext ctx) async => const Pass(JobOutcome.done());
}

JobHandler<String> _noteJob(String _) => const _NoteJob();

const _job = Job<String, String>(name: 'Note', incoming: _text, create: _noteJob);

Checked<App<String, String>> _app({bool outbox = true, bool relayJob = false, Authenticator<String>? auth}) =>
    App.build(
      routes: const [],
      root: 'deps',
      work: FakeUnitOfWork<String>(),
      authenticator: auth,
      effects: outbox
          ? EffectHandling(outbox: (_) => FakeOutboxStore(), relay: relayJob ? const RelayJobOptions() : null)
          : const EffectHandling(),
      jobs: relayJob ? Jobs(registry: JobRegistry(const [_job]), store: (_) => FakeJobStore()) : const Jobs(),
    );

App<String, String> _built({bool outbox = true, bool relayJob = false}) =>
    (_app(outbox: outbox, relayJob: relayJob) as Pass<App<String, String>>).value;

Issue _issue() => Issue(const Unavailable());

Checked<App<String, String>> _versionedApp() => App.build(
  routes: const [],
  root: 'deps',
  work: FakeUnitOfWork<String>(),
  versions: VersionPolicy(
    scheme: .major,
    versions: [VersionInfo(const ApiVersion.major(1), released: DateTime.utc(2026))],
  ),
);

void main() {
  test('the constants have the values of the servers', () {
    expect(exitConfig, 78);
    expect(configExitCode, exitConfig);
    expect(defaultShutdownTimeout, const Duration(seconds: 10));
  });

  group('buildForRuntime', () {
    test('gives the app of a build that passes, and writes nothing', () async {
      final errors = StringBuffer();
      final built = await buildForRuntime(_app, runtime: 'shelf', errors: errors);
      expect(built, isA<Pass<App<String, String>>>());
      expect('$errors', isEmpty);
    });

    test('gives a Fail with Unexpected if the build throws, and writes the issue', () async {
      final errors = StringBuffer();
      final built = await buildForRuntime<String, String>(
        () => throw StateError('no root'),
        runtime: 'shelf',
        errors: errors,
      );
      expect(built.issuesOrNull!.single.kind, isA<Unexpected>());
      expect('$errors', startsWith('The app did not build. Issues: 1.\n  - '));
    });

    test('writes each issue of a Fail under the title', () async {
      final errors = StringBuffer();
      final built = await buildForRuntime<String, String>(
        () => Fail(Issues.of(_issue(), [_issue()])),
        runtime: 'relic',
        errors: errors,
        title: 'The cadence app did not build.',
      );
      expect(built.issuesOrNull, hasLength(2));
      final lines = '$errors'.trim().split('\n');
      expect(lines.first, 'The cadence app did not build. Issues: 2.');
      expect(lines.skip(1), everyElement(startsWith('  - ')));
      expect(lines, hasLength(3));
    });

    test('refuses an authenticator that trusts a gateway, with the name of the runtime', () async {
      final errors = StringBuffer();
      final built = await buildForRuntime(
        () => _app(auth: const _Trusting()),
        runtime: 'relic',
        errors: errors,
      );
      final issue = built.issuesOrNull!.single;
      expect(issue.kind, isA<Inconsistent>());
      expect(issue.pointer, '/settings/authenticator');
      expect('$errors', contains('relic has no gateway'));
    });

    test('writes nothing if it has no sink for the errors', () async {
      final built = await buildForRuntime<String, String>(() => throw StateError('no root'), runtime: 'shelf');
      expect(built, isA<Fail<App<String, String>>>());
    });
  });

  group('relayWorkerOf', () {
    test('gives null with no options', () {
      final out = StringBuffer();
      expect(relayWorkerOf(_built(), relay: null, jobs: false, out: out, errors: out).valueOrNull, isNull);
      expect('$out', isEmpty);
    });

    test('gives null if the jobs run the built-in relay job', () {
      final app = _built(relayJob: true);
      expect(app.jobRegistry.jobs.map((job) => job.name), contains(RelayJobOptions.name));
      final result = relayWorkerOf(
        app,
        relay: const RelayOptions(),
        jobs: true,
        out: StringBuffer(),
        errors: StringBuffer(),
      );
      expect(result, isA<Pass<RelayWorker<String, String>?>>());
      expect(result.valueOrNull, isNull);
    });

    test('makes a relay that did not start', () {
      final worker = relayWorkerOf(
        _built(),
        relay: const RelayOptions(batch: 7),
        jobs: false,
        out: StringBuffer(),
        errors: StringBuffer(),
      ).valueOrNull!;
      expect(worker.relay.batch, 7);
      expect(worker.running, isFalse);
    });

    test('gives a Fail and writes the issues if the app has no outbox', () {
      final errors = StringBuffer();
      final result = relayWorkerOf(
        _built(outbox: false),
        relay: const RelayOptions(),
        jobs: false,
        out: StringBuffer(),
        errors: errors,
      );
      expect(result, isA<Fail<RelayWorker<String, String>?>>());
      expect('$errors', startsWith('The outbox relay did not start. Issues: '));
    });
  });

  group('startRelayWorker', () {
    test('starts the worker and writes its options', () async {
      final out = StringBuffer();
      final worker = relayWorkerOf(
        _built(),
        relay: const RelayOptions(batch: 7, idle: Duration(milliseconds: 20)),
        jobs: false,
        out: out,
        errors: out,
      ).valueOrNull!;
      startRelayWorker(worker, relay: const RelayOptions(), out: out);
      addTearDown(() => worker.stop(timeout: Duration.zero));
      expect(worker.running, isTrue);
      expect('$out', 'Outbox relay: batch 7, idle 20 ms\n');
    });

    test('names the relay job if there is no worker', () {
      final out = StringBuffer();
      startRelayWorker(null, relay: const RelayOptions(), out: out);
      expect('$out', 'Outbox relay: the job ${RelayJobOptions.name}\n');
    });

    test('writes nothing with no worker and no options', () {
      final out = StringBuffer();
      startRelayWorker(null, relay: null, out: out);
      expect('$out', isEmpty);
    });
  });

  group('writeRelayBatch', () {
    test('writes the issues of a failed claim', () {
      final out = StringBuffer();
      final errors = StringBuffer();
      writeRelayBatch(Fail(Issues.of(_issue())), out, errors);
      expect('$out', isEmpty);
      expect('$errors', startsWith('The outbox relay did not claim a batch. Issues: 1.\n  - '));
    });

    test('writes nothing for a batch with no entries', () {
      final out = StringBuffer();
      writeRelayBatch(const Pass(RelayReport()), out, out);
      expect('$out', isEmpty);
    });

    test('writes the report, and the issues of each entry that failed', () {
      final out = StringBuffer();
      final errors = StringBuffer();
      writeRelayBatch(
        Pass(RelayReport(claimed: 2, delivered: 1, failures: {'e1': Issues.of(_issue())})),
        out,
        errors,
      );
      expect('$out', startsWith('Outbox relay: RelayReport(claimed: 2, delivered: 1, failed: 1'));
      expect('$errors', startsWith('The outbox relay did not deliver e1. Issues: 1.\n  - '));
    });
  });

  test('the default unread limit of a body is 1 MiB', () {
    expect(GuardedBody.defaultUnreadLimit, 1024 * 1024);
  });

  test('writeIssues writes the title with the count, and one line for each issue', () {
    final out = StringBuffer();
    writeIssues(out, 'The app did not build.', Issues.of(_issue(), [_issue()]));
    final line = '  - ${_issue().describe()}';
    expect('$out', 'The app did not build. Issues: 2.\n$line\n$line\n');
  });

  group('jobWorkersOf', () {
    test('gives null if the server does not run the jobs', () {
      expect(jobWorkersOf(_built(relayJob: true), jobs: false, errors: StringBuffer()), isNull);
    });

    test('gives null if the app has no job', () {
      expect(jobWorkersOf(_built(), jobs: true, errors: StringBuffer()), isNull);
    });

    test('makes workers that did not start', () {
      final workers = jobWorkersOf(_built(relayJob: true), jobs: true, errors: StringBuffer());
      expect(workers?.running, isFalse);
    });
  });

  group('startJobWorkers', () {
    test('starts the workers and writes the queues', () async {
      final out = StringBuffer();
      final workers = jobWorkersOf(_built(relayJob: true), jobs: true, errors: out)!;
      startJobWorkers(workers, out: out);
      addTearDown(() => workers.stop(timeout: Duration.zero));
      expect(workers.running, isTrue);
      expect('$out', startsWith('Jobs: '));
    });

    test('writes nothing with no workers', () {
      final out = StringBuffer();
      startJobWorkers(null, out: out);
      expect('$out', isEmpty);
    });
  });

  group('isAdminPath', () {
    test('the prefix and a path under it are admin paths', () {
      expect(isAdminPath(_built(), '/_admin', '/_admin'), isTrue);
      expect(isAdminPath(_built(), '/_admin', '/_admin/info'), isTrue);
    });

    test('a path that only starts with the same text is not an admin path', () {
      expect(isAdminPath(_built(), '/_admin', '/_administrator'), isFalse);
      expect(isAdminPath(_built(), '/_admin', '/notes'), isFalse);
    });

    test('an admin path after a path version is an admin path', () {
      expect(isAdminPath(_versionedApp().valueOrNull!, '/_admin', '/v1/_admin/info'), isTrue);
    });
  });

  test('stopSignals stops to watch the signals when the subscription ends', () async {
    final subscription = stopSignals().listen((_) {});
    await expectLater(subscription.cancel(), completes);
  });
}
