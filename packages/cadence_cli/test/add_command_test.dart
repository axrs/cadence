import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/add_command.dart';
import 'package:test/test.dart';

/// A declaration of a class whose name ends with `Handler`.
final _handlerClass = RegExp(
  r'^(?:abstract |sealed |final |base |interface )*class ([A-Z]\w*Handler)\b',
  multiLine: true,
);

/// The lines that tell how to register a job of the dependencies `NotesDeps`.
final registerJobs = [
  contains('jobs: Jobs(registry: JobRegistry([sendReminderJob<NotesDeps>()]), store: (deps) => <the job store>),'),
  contains('effects: EffectHandling(outbox: (deps) => <the outbox store>),'),
  contains('documentation/guides/jobs.md'),
];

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

  test('parse reads job <Name> and webhook <provider>', () {
    expect(
      (AddOptions.tryParse(['job', 'SendReminder'])!.kind, AddOptions.tryParse(['webhook', 'stripe'])!.name),
      (
        'job',
        'stripe',
      ),
    );
  });

  for (final arguments in [
    <String>[],
    ['job'],
    ['job', 'A', 'B'],
    ['task', 'A'],
    ['job', '--name'],
  ]) {
    test('parse refuses $arguments', () {
      expect(AddOptions.tryParse(arguments), isNull);
    });
  }

  test('a folder with no pubspec gives an error', () async {
    expect(await run(['job', 'SendReminder']), exitConfig);
    expect('$err', contains('there is no pubspec.yaml with a name'));
  });

  group('in a folder with a pubspec', () {
    setUp(() => File('${directory.path}/pubspec.yaml').writeAsStringSync('name: my_service\n'));

    for (final (arguments, message) in [
      (['job', 'send_reminder'], 'the name send_reminder is not Pascal case'),
      (['job', 'Job'], 'the job Job gets the class JobHandler, which cadence also exports'),
      (['job', 'Action'], 'ActionHandler'),
      (['webhook', 'github'], 'no webhook for the provider github. The providers are: stripe.'),
    ]) {
      test('add ${arguments.join(' ')} gives 64', () async {
        expect(await run(arguments), exitUsage);
        expect('$err', contains(message));
      });
    }

    test('add job writes the job, and tells how to register it', () async {
      expect(await run(['job', 'SendReminder']), exitOk);
      expect(
        '$out',
        allOf(contains('Wrote lib/jobs/send_reminder_job.dart.'), contains('sendReminderJob<YourDeps>()')),
      );
    });

    test('add job of a file that is there gives an error', () async {
      await run(['job', 'SendReminder']);
      expect(await run(['job', 'SendReminder']), exitProblem);
      expect('$err', contains('the file lib/jobs/send_reminder_job.dart is there already'));
    });
  });

  group('with an app function in cadence.yaml', () {
    late File app;
    setUp(() {
      File('${directory.path}/pubspec.yaml').writeAsStringSync('name: my_service\n');
      File('${directory.path}/cadence.yaml').writeAsStringSync(
        'app: package:my_service/app.dart#buildApp\nroots:\n  tooling: package:my_service/app.dart#toolingRoot\n',
      );
      app = File('${directory.path}/lib/app.dart')..createSync(recursive: true);
    });

    for (final (source, type) in [
      ('Checked<SimpleApp<NotesDeps>> buildApp(NotesDeps deps) => throw 0;', 'NotesDeps'),
      ('Future<Checked<App<ShopRoot, ShopDeps>>> buildApp(ShopRoot root) async => throw 0;', 'ShopDeps'),
      ('Object buildApp() => 0;', null),
    ]) {
      test('dependenciesType reads $type from $source', () async {
        app.writeAsStringSync(source);
        expect(await dependenciesType(directory, 'my_service'), type);
      });
    }

    test('add job with no type of the dependencies writes YourDeps', () async {
      app.writeAsStringSync('Object buildApp() => 0;');
      expect(await run(['job', 'SendReminder']), exitOk);
      expect('$out', isNot(contains('NotesDeps')));
    });

    test('add job writes the job with the type of the dependencies, and tells how to register it', () async {
      app.writeAsStringSync('Checked<SimpleApp<NotesDeps>> buildApp(NotesDeps deps) => throw 0;');
      expect(await run(['job', 'SendReminder']), exitOk);
      expect('$out', allOf(registerJobs));
      expect(File('${directory.path}/lib/jobs/send_reminder_job.dart').readAsStringSync(), contains('<NotesDeps>'));
    });
  });

  test('the list of the handler classes of cadence is complete', () {
    final declared = Directory('../cadence/lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'))
        .expand((file) => _handlerClass.allMatches(file.readAsStringSync()))
        .map((match) => match[1]!)
        .toSet();
    expect(cadenceHandlerClasses, declared);
  });
}
