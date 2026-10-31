import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:test/test.dart';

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

  Future<int> run(List<String> arguments) => runCli(['add', ...arguments], directory: directory, out: out, err: err);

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
}
