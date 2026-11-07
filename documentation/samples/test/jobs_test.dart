import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/guides/jobs.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// A mailer that fails the first [failures] sends with `UpstreamTimedOut`.
final class FakeMailer implements Mailer {
  FakeMailer({this.failures = 0});

  int failures;
  final sent = <(String, String)>[];

  @override
  Future<Checked<void>> send(String to, String template, {required String key}) async {
    if (failures > 0) {
      failures--;
      return Fail(Issues.single(const UpstreamTimedOut('mail')));
    }
    sent.add((to, template));
    return const Pass(null);
  }
}

// #docregion test
void main() {
  MkApp<MailDeps> appOf(Mailer mailer, {DateTime? now}) => MkApp(
    routes: memberRoutes,
    dependencies: MailDeps(mailer),
    jobs: Jobs(registry: mailJobs),
    clock: MkClock(now ?? DateTime.utc(2026, 12, 9, 12)),
  );

  test('a request records the job; the job sends the email', () async {
    final mailer = FakeMailer();
    final app = appOf(mailer);
    expect(await app.send(MkRequest.post('/members', data: {'email': 'ana@example.com'})), hasStatus(202));
    await app.jobs.relay();
    expect(
      app.jobs.queued,
      orderedEquals([isJob(sendWelcome).having((input) => input.email, 'email', 'ana@example.com')]),
    );

    expect(await app.jobs.runQueued(), allJobsDone);
    expect(mailer.sent, [('ana@example.com', 'welcome')]);
  });

  test('a timeout of the mailer retries with backoff, then the email goes', () async {
    final mailer = FakeMailer(failures: 2);
    final app = appOf(mailer);
    await app.jobs.enqueue(sendWelcome, (email: 'bo@example.com'));
    final report = await app.jobs.runUntilSettled(); // Moves the clock through each backoff.
    expect(report.attempts, 3);
    expect(mailer.sent, hasLength(1));
  });

  test('the nightly cleanup runs one time for the latest slot that it missed', () async {
    // 03:00 in Brisbane is 17:00 UTC. The first slot is 30 seconds after the start of the test.
    final app = appOf(FakeMailer(), now: DateTime.utc(2026, 12, 9, 16, 59, 30));
    app.clock.advance(const Duration(minutes: 1));
    expect((await app.jobs.runDue()).ran(nightlyCleanup), hasLength(1));

    // The server stops for three nights. When it starts again, the latest slot runs, one time.
    app.clock.advance(const Duration(days: 3));
    expect((await app.jobs.runDue()).ran(nightlyCleanup), hasLength(1));
    expect(app.dependencies.cleanups.last, DateTime.utc(2026, 12, 12, 17));
  });

  test('each job contract gives the same input back', () => expectJobContracts(appOf(FakeMailer()).app));

  test('one job handler, with no app', () async {
    final probe = JobProbe(SendWelcomeHandler(MailDeps(FakeMailer())));
    expect(await probe.run((email: 'cy@example.com')), isPass());
  });
}
// #enddocregion test
