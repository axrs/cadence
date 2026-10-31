@Tags(['e2e'])
library;

import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:test/test.dart';

/// The packages of this workspace, by name, with their folders. The cadence packages are not on pub.dev.
Map<String, String> _workspacePackages() => {
  for (final entity in Directory('..').listSync())
    if (entity is Directory && File('${entity.path}/pubspec.yaml').existsSync())
      entity.uri.pathSegments.where((part) => part.isNotEmpty).last: entity.absolute.path.replaceAll(r'\', '/'),
};

void main() {
  late Directory directory;
  late StringBuffer out;
  late StringBuffer err;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('cadence_add_');
    out = StringBuffer();
    err = StringBuffer();
  });

  tearDown(() => directory.delete(recursive: true));

  Future<int> run(List<String> arguments, [Directory? folder]) =>
      runCli(['add', ...arguments], directory: folder ?? directory, out: out, err: err);

  test('parse reads job <Name> and webhook <provider>, and refuses other arguments', () {
    expect(
      (AddOptions.parse(['job', 'SendReminder'])!.kind, AddOptions.parse(['webhook', 'stripe'])!.name),
      (
        'job',
        'stripe',
      ),
    );
    for (final arguments in [
      <String>[],
      ['job'],
      ['job', 'A', 'B'],
      ['task', 'A'],
      ['job', '--name'],
    ]) {
      expect(AddOptions.parse(arguments), isNull, reason: '$arguments');
    }
  });

  test('a wrong name, an unknown provider, no pubspec, or a file that is there, gives an error', () async {
    expect(await run(['job', 'SendReminder']), exitConfig);
    expect('$err', contains('there is no pubspec.yaml with a name'));
    File('${directory.path}/pubspec.yaml').writeAsStringSync('name: my_service\n');
    expect(await run(['job', 'send_reminder']), exitUsage);
    expect('$err', contains('the name send_reminder is not Pascal case'));
    expect(await run(['webhook', 'github']), exitUsage);
    expect('$err', contains('no webhook for the provider github. The providers are: stripe.'));
    expect(await run(['job', 'SendReminder']), exitOk);
    expect('$out', allOf(contains('Wrote lib/jobs/send_reminder_job.dart.'), contains('sendReminderJob<YourDeps>()')));
    expect(await run(['job', 'SendReminder']), exitProblem);
    expect('$err', contains('the file lib/jobs/send_reminder_job.dart is there already'));
  });

  test(
    'a job and a Stripe webhook in a new shelf project have no analysis issue, and their tests pass',
    () async {
      final created = await create(
        const CreateOptions(name: 'my_notes'),
        directory: directory,
        out: out,
        err: err,
        overrides: _workspacePackages(),
        offline: true,
      );
      expect(created, exitOk, reason: '$err');
      final service = Directory('${directory.path}/my_notes/my_notes_service');
      expect(await run(['job', 'SendReminder'], service), exitOk, reason: '$err');
      expect(await run(['webhook', 'stripe'], service), exitOk, reason: '$err');
      for (final arguments in [
        ['pub', 'add', 'cadence_webhooks', '--offline'],
        ['format', '.'],
        ['analyze', '--fatal-infos'],
        ['test', 'test/jobs', 'test/webhooks'],
      ]) {
        final result = await dartStep(arguments, service.path);
        expect(result.valueOrNull?.$1, 0, reason: 'dart ${arguments.join(' ')}:\n${result.valueOrNull?.$2}');
      }
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
