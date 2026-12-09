import 'dart:convert';
import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/jobs_command.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';

const _result = {
  'issues': <Object?>[],
  'now': '2026-12-09T10:00:00.000Z',
  'queues': [
    {'name': 'standard', 'concurrency': 1},
    {'name': 'mail', 'concurrency': 4},
  ],
  'jobs': [
    {'name': 'SendReminder', 'queue': 'mail', 'timeout': 60000, 'maxAttempts': 5},
    {
      'name': 'NightlyReport',
      'queue': 'standard',
      'timeout': 7200000,
      'maxAttempts': 3,
      'schedule': 'Schedule.cron(0 3 * * *, Australia/Brisbane)',
      'zone': 'Australia/Brisbane',
      'overlap': 'skip',
      'catchUp': 'latestOnly',
      'next': [
        {'utc': '2026-12-09T17:00:00.000Z', 'local': '2026-12-10 03:00 +10:00'},
      ],
    },
  ],
};

/// A line of a next slot, with the time in Brisbane and the time in UTC.
final _nextSlot = RegExp(r'^    next (.+) \+10:00 Australia/Brisbane \((.+)\)$');

/// A time in UTC at 17:00.
final _utc17 = predicate<DateTime>((utc) => utc.isUtc && utc.hour == 17 && utc.minute == 0, 'a time in UTC at 17:00');

void main() {
  late Directory dir;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cadence_cli_');
    await File('${dir.path}/cadence.yaml').writeAsString(shop);
    out = StringBuffer();
    err = StringBuffer();
  });
  tearDown(() => dir.delete(recursive: true));

  Future<int> cli(List<String> arguments, FakeAppRunner runner) =>
      runCli(arguments, directory: dir, out: out, err: err, runner: runner);

  test('runs the jobs runner, and writes the queues, the jobs and the next slots', () async {
    final runner = FakeAppRunner(const Pass(_result));
    expect(await cli(const ['job', 'list'], runner), exitOk);
    final (name, source) = runner.runs.single;
    expect(name, 'jobs');
    expect(source, contains("import 'package:timezone/timezone.dart' as tz;"));
    expect(out.toString().split('\n'), [
      'Queues:',
      '  standard  concurrency 1',
      '  mail  concurrency 4',
      'Jobs:',
      '  SendReminder   queue mail  timeout 1m  attempts 5',
      '  NightlyReport  queue standard  timeout 2h  attempts 3',
      '    Schedule.cron(0 3 * * *, Australia/Brisbane), overlap skip, catch up latestOnly',
      '    next 2026-12-10 03:00 +10:00 Australia/Brisbane (2026-12-09T17:00:00.000Z)',
      '',
    ]);
  });

  test('with --json, writes the time, the queues and the jobs as JSON', () async {
    expect(await cli(const ['job', 'list', '--json'], FakeAppRunner(const Pass(_result))), exitOk);
    expect(jsonDecode(out.toString()), {'now': _result['now'], 'queues': _result['queues'], 'jobs': _result['jobs']});
  });

  test('says so if the app has no jobs', () async {
    final runner = FakeAppRunner(const Pass({'issues': [], 'now': '', 'queues': [], 'jobs': []}));
    expect(await cli(const ['job', 'list'], runner), exitOk);
    expect(out.toString(), 'The app has no jobs.\n');
  });

  test('if the app does not build, lists every issue, and gives 1', () async {
    final runner = FakeAppRunner(
      const Pass({
        'issues': [
          {'code': 'cadence.invalid_format', 'pointer': '/jobs/NightlyReport', 'reason': 'the zone Mars/Base'},
        ],
      }),
    );
    expect(await cli(const ['job', 'list'], runner), exitProblem);
    expect(err.toString(), contains('App.build found 1 issue(s), so there is no listing of the jobs:'));
    expect(err.toString(), contains('  - cadence.invalid_format at /jobs/NightlyReport: the zone Mars/Base'));
  });

  test('refuses an unknown option', () async {
    expect(await cli(const ['job', 'list', '--all'], FakeAppRunner(const Pass(_result))), exitUsage);
  });

  test('the old command jobs still works for one version, and writes a hint that names job list', () async {
    expect(await cli(const ['jobs', '--json'], FakeAppRunner(const Pass(_result))), exitOk);
    expect(jsonDecode(out.toString()), {'now': _result['now'], 'queues': _result['queues'], 'jobs': _result['jobs']});
    expect(
      err.toString(),
      'cadence: cadence jobs is now cadence job list. The old spelling works for one more version only.\n',
    );
  });

  test(
    'lists a cron job of the example shop with its next slots in its zone and in UTC',
    tags: 'e2e',
    () async {
      final service = shopDirectory.absolute;
      // The app is in a hidden folder of the shop. Thus `dart analyze` and `dart format` of the repository do not see
      // it while the test runs.
      final appFile = File('${service.path}/.dart_tool/cadence_test/jobs_app.dart');
      await appFile.create(recursive: true);
      await appFile.writeAsString(_jobsApp);
      addTearDown(() async {
        if (appFile.existsSync()) await appFile.delete();
      });
      final config = CadenceConfig(
        app: FunctionRef(appFile.absolute.uri, 'buildJobsApp'),
        tooling: FunctionRef(Uri.parse('package:shop_service/roots.dart'), 'toolingRoot'),
      );
      final code = await jobs(config, directory: service, runner: const DartAppRunner(), out: out, err: err);
      expect(err.toString(), isEmpty);
      expect(code, exitOk);
      final lines = out.toString().split('\n');
      expect(
        lines,
        containsAll([
          matches(RegExp(r'^  Nightly +queue reports  timeout 1m  attempts 5$')),
          '  reports  concurrency 2',
          '    Schedule.cron(0 3 * * *, Australia/Brisbane), overlap skip, catch up latestOnly',
        ]),
      );
      final slots = lines.map(_nextSlot.firstMatch).nonNulls;
      expect(slots.map((match) => match[1]), [endsWith(' 03:00'), endsWith(' 03:00'), endsWith(' 03:00')]);
      expect(slots.map((match) => DateTime.parse(match[2]!)), everyElement(_utc17));
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

/// An app of the shop with a job each night in Brisbane. Only the last test imports the file.
const _jobsApp = r'''
import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:shop_service/shop_service.dart';

final _store = FakeJobStore();

Checked<App<ShopRoot, ShopDeps>> buildJobsApp(ShopRoot root, {required Authenticator<ShopDeps> auth}) =>
    App.build<ShopRoot, ShopDeps>(
      routes: shopRoutes,
      root: root,
      work: shopWork,
      unbound: ShopDeps.unbound,
      idempotency: IdempotencyKeys(store: (deps) => deps.idempotency),
      effects: EffectHandling(registry: shopEffects, outbox: (deps) => deps.outbox),
      jobs: Jobs(registry: JobRegistry(
        [
          ScheduledJob<ShopDeps>(
            name: 'Nightly',
            schedule: const Schedule.cron('0 3 * * *', zone: 'Australia/Brisbane'),
            queue: const JobQueue('reports'),
            create: (_) => const _Nightly(),
          ),
        ],
        queues: {const JobQueue('reports'): const QueueOptions(concurrency: 2)},
      ), store: (_) => _store),
      authenticator: auth,
      paging: MkApp.testPaging,
    );

final class _Nightly extends JobHandler<DateTime> {
  const _Nightly();

  @override
  Future<Checked<JobOutcome>> run(DateTime slot, JobContext ctx) async => const Pass(JobOutcome.done());
}
''';
