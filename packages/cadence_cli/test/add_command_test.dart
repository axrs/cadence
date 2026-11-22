import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/add_command.dart';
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
    expect(await run(['job', 'Job']), exitUsage);
    expect('$err', contains('the job Job gets the class JobHandler, which cadence also exports'));
    expect(await run(['job', 'Action']), exitUsage);
    expect(await run(['webhook', 'github']), exitUsage);
    expect('$err', contains('no webhook for the provider github. The providers are: stripe.'));
    expect(await run(['job', 'SendReminder']), exitOk);
    expect('$out', allOf(contains('Wrote lib/jobs/send_reminder_job.dart.'), contains('sendReminderJob<YourDeps>()')));
    expect(await run(['job', 'SendReminder']), exitProblem);
    expect('$err', contains('the file lib/jobs/send_reminder_job.dart is there already'));
  });

  test('dependenciesType reads the type of the dependencies from the app function of cadence.yaml', () async {
    File('${directory.path}/pubspec.yaml').writeAsStringSync('name: my_service\n');
    File('${directory.path}/cadence.yaml').writeAsStringSync(
      'app: package:my_service/app.dart#buildApp\nroots:\n  tooling: package:my_service/app.dart#toolingRoot\n',
    );
    final app = File('${directory.path}/lib/app.dart')..createSync(recursive: true);
    final cases = {
      'Checked<SimpleApp<NotesDeps>> buildApp(NotesDeps deps) => throw 0;': 'NotesDeps',
      'Future<Checked<App<ShopRoot, ShopDeps>>> buildApp(ShopRoot root) async => throw 0;': 'ShopDeps',
      'Object buildApp() => 0;': null,
    };
    for (final MapEntry(key: source, value: type) in cases.entries) {
      app.writeAsStringSync(source);
      expect(await dependenciesType(directory, 'my_service'), type, reason: source);
    }
    expect(await run(['job', 'SendReminder']), exitOk);
    expect('$out', isNot(contains('NotesDeps')));
    app.writeAsStringSync(cases.keys.first);
    File('${directory.path}/lib/jobs/send_reminder_job.dart').deleteSync();
    File('${directory.path}/test/jobs/send_reminder_job_test.dart').deleteSync();
    expect(await run(['job', 'SendReminder']), exitOk);
    expect(
      '$out',
      allOf(
        contains(
          'jobs: Jobs(registry: JobRegistry([sendReminderJob<NotesDeps>()]), store: (deps) => <the job store>),',
        ),
        contains('effects: EffectHandling(outbox: (deps) => <the outbox store>),'),
        contains('documentation/guides/jobs.md'),
      ),
    );
    expect(File('${directory.path}/lib/jobs/send_reminder_job.dart').readAsStringSync(), contains('<NotesDeps>'));
  });

  test('the list of the handler classes of cadence is complete', () {
    final declared = {
      for (final file in Directory('../cadence/lib').listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.dart'))
          for (final match in RegExp(
            r'^(?:abstract |sealed |final |base |interface )*class ([A-Z]\w*Handler)\b',
            multiLine: true,
          ).allMatches(file.readAsStringSync()))
            match[1]!,
    };
    expect(cadenceHandlerClasses, declared);
  });
}
