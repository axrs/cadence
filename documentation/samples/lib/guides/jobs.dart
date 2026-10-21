/// The samples of the guide to background jobs and schedules.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// A service that sends email. A failure gives a `Fail` with `UpstreamFailed` or `UpstreamTimedOut`.
abstract interface class Mailer {
  /// Sends the email of [template] to [to]. The [key] makes a second send of the same key do nothing.
  Future<Checked<void>> send(String to, String template, {required String key});
}

/// The dependencies of the sample.
final class MailDeps {
  /// Makes the dependencies with the [mailer].
  MailDeps(this.mailer);

  /// The service that sends email.
  final Mailer mailer;

  /// The times that the cleanup ran.
  final cleanups = <DateTime>[];
}

// #docregion job
/// The input of the job: the address of a new member.
typedef IncomingWelcome = ({String email});

Checked<IncomingWelcome> _readWelcome(ObjectReader f) {
  final email = f.required('email', const TextRule(minLength: 3, maxLength: 254));
  return f.build(() => (email: email()));
}

/// Sends the welcome email. The input goes into the queue as Data, so the job has a contract.
const sendWelcome = Job<IncomingWelcome, MailDeps>(
  name: 'SendWelcome',
  incoming: Contract(name: 'IncomingWelcome', schema: ObjectRule(_readWelcome), toData: _welcomeData),
  create: SendWelcomeHandler.new,
  retry: RetryPolicy(
    maxAttempts: 5,
    backoff: Backoff.exponential(first: Duration(seconds: 10), max: Duration(minutes: 10)),
  ),
  timeout: Duration(seconds: 30),
);

Object? _welcomeData(IncomingWelcome welcome) => {'email': welcome.email};

/// Sends one welcome email. The id of the job is the same in each attempt, so it is the idempotency key.
final class SendWelcomeHandler extends JobHandler<IncomingWelcome> {
  /// Makes the handler.
  SendWelcomeHandler(this.deps);

  /// The dependencies of the job.
  final MailDeps deps;

  @override
  Future<Checked<JobOutcome>> run(IncomingWelcome input, JobContext ctx) async =>
      (await deps.mailer.send(input.email, 'welcome', key: ctx.jobId)).map((_) => const JobOutcome.done());
}
// #enddocregion job

// #docregion schedule
/// Runs at 03:00 each night in Brisbane. The input is the slot: the time that the run is for.
const nightlyCleanup = ScheduledJob<MailDeps>(
  name: 'NightlyCleanup',
  schedule: Schedule.cron('0 3 * * *', zone: 'Australia/Brisbane'),
  create: CleanupHandler.new,
);

/// Records the slot of each run.
final class CleanupHandler extends JobHandler<DateTime> {
  /// Makes the handler.
  CleanupHandler(this.deps);

  /// The dependencies of the job.
  final MailDeps deps;

  @override
  Future<Checked<JobOutcome>> run(DateTime slot, JobContext ctx) async {
    deps.cleanups.add(slot);
    return const Pass(JobOutcome.done());
  }
}
// #enddocregion schedule

/// A request to join.
typedef IncomingJoin = ({String email});

Checked<IncomingJoin> _readJoin(RequestReader r) {
  final body = r.body(const ObjectRule<IncomingJoin>(_readWelcome));
  return r.build(() => body());
}

/// `POST /members`: adds a member.
const join = Endpoint<IncomingJoin>.post(
  '/members',
  name: 'Join',
  incoming: RequestContract(name: 'IncomingJoin', read: _readJoin, body: BodyRule.required),
  authentication: Authentication.none,
  idempotency: Idempotency.notApplicable(reason: 'the sample has no store'),
  responses: {202: ResponseSpec.empty()},
);

// #docregion enqueue
/// Records the job as an effect. If the request rolls back, the job does not exist.
final class JoinHandler extends ActionHandler<IncomingJoin> {
  /// Makes the handler.
  const JoinHandler();

  @override
  Future<Reply> handle(IncomingJoin incoming, RequestContext ctx) async {
    ctx.effects.enqueue(sendWelcome, (email: incoming.email));
    return Reply.accepted();
  }
}
// #enddocregion enqueue

/// The routes of the sample.
const memberRoutes = <Route<Object?, MailDeps>>[Route<IncomingJoin, MailDeps>.of(join, _joinHandler)];

JoinHandler _joinHandler(MailDeps deps) => const JoinHandler();

/// The jobs of the app.
final mailJobs = JobRegistry<MailDeps>([sendWelcome, nightlyCleanup]);
