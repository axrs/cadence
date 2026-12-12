/// The command `cadence add`: a job or a webhook endpoint, with its test, in the service of `cadence.yaml`.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'cadence_config.dart';
import 'exit_codes.dart';

part 'add_templates.dart';

/// The options of `cadence add`.
final class AddOptions {
  /// Makes the options.
  const AddOptions({required this.kind, required this.name});

  /// Reads the options from [arguments]: `job <Name>` or `webhook <provider>`. Gives `null` if they are not correct.
  static AddOptions? tryParse(List<String> arguments) => switch (arguments) {
    ['job', final name] when !name.startsWith('-') => .new(kind: 'job', name: name),
    ['webhook', final provider] when !provider.startsWith('-') => .new(kind: 'webhook', name: provider),
    _ => null,
  };

  /// What to add: `job` or `webhook`.
  final String kind;

  /// The name of the job in Pascal case, for example `SendReminder`, or the provider of the webhook, `stripe`.
  final String name;
}

/// The providers of `cadence add webhook`.
const _providers = {'stripe'};

final _pascal = RegExp(r'^[A-Z][a-z0-9]*([A-Z][a-z0-9]*)*$');

/// Runs `cadence add`, and gives the exit code.
///
/// The command writes the files to the service in [directory], the folder of `cadence.yaml`:
///
/// - `job <Name>`: `lib/jobs/<name>_job.dart` and `test/jobs/<name>_job_test.dart`.
/// - `webhook stripe`: `lib/webhooks/stripe_webhook.dart` and `test/webhooks/stripe_webhook_test.dart`.
///
/// The code is generic in the dependencies of the app, so it compiles in each service. The command writes to [out]
/// the lines to add to the app and to the test fixture. No command writes the files again.
///
/// The exit code is [exitUsage] for a name that is not Pascal case or an unknown provider. It is [exitProblem] if a
/// file is there already or cannot be written. Else it is [exitOk]. This method does not throw.
Future<int> add(
  AddOptions options, {
  required Directory directory,
  required String package,
  required StringSink out,
  required StringSink err,
}) async {
  final target = (package: package, deps: await dependenciesType(directory, package) ?? 'YourDeps');
  final addition = switch (options.kind) {
    'job' => _jobAddition(options.name, target),
    _ => _webhookAddition(options.name, target),
  };
  switch (addition) {
    case Fail(:final issues):
      err.writeln('cadence add: ${(issues.first.hint! as Because).reason}');
      return exitUsage;
    case Pass(value: (:final files, :final next)):
      if (_writeFiles(directory, files, out: out, err: err) case final code?) return code;
      out
        ..writeln()
        ..writeln(next.join('\n'));
      return exitOk;
  }
}

/// The package of the service, and the type of the dependencies of its app.
typedef _Target = ({String package, String deps});

/// The files that `cadence add` writes, and the next steps that it shows.
typedef _Addition = ({Map<String, String> files, List<String> next});

/// The next steps of each job: the work and the outbox store.
const _jobNeeds = [
  'The jobs also need a unit of work and an outbox store. Give App.build a work, and',
  '  effects: EffectHandling(outbox: (deps) => <the outbox store>),',
  'See the guide documentation/guides/jobs.md. In a test, MkApp gives a fake job store, outbox store and work.',
];

/// Gives a `Fail` with the [reason] as the hint of its issue.
Checked<_Addition> _refused(String reason) =>
    Fail(Issues.single(const InvalidFormat(Format.pattern('name')), hint: Because(reason)));

/// Gives the files and the next steps of the job [name], or a `Fail` if the name is not correct.
Checked<_Addition> _jobAddition(String name, _Target target) {
  if (_jobNameProblem(name) case final problem?) return _refused(problem);
  final snake = name.replaceAllMapped(RegExp('(?<=[a-z0-9])[A-Z]'), (match) => '_${match[0] ?? ''}').toLowerCase();
  final camel = '${name[0].toLowerCase()}${name.substring(1)}';
  String fill(String text) => text
      .replaceAll('__package__', target.package)
      .replaceAll('__jobCamel__', camel)
      .replaceAll('__Job__', name)
      .replaceAll('__job__', snake)
      .replaceAll('YourDeps', target.deps);
  return Pass((
    files: {'lib/jobs/${snake}_job.dart': fill(_jobFile), 'test/jobs/${snake}_job_test.dart': fill(_jobTest)},
    next: [
      'Add the job to the jobs of the app, in App.build:',
      '  jobs: Jobs(registry: JobRegistry([${camel}Job<${target.deps}>()]), store: (deps) => <the job store>),',
      ..._jobNeeds,
    ],
  ));
}

/// Gives why the job [name] is not correct, or `null` if it is correct.
String? _jobNameProblem(String name) {
  if (!_pascal.hasMatch(name)) return 'the name $name is not Pascal case, for example SendReminder.';
  if (!cadenceHandlerClasses.contains('${name}Handler')) return null;
  return 'the job $name gets the class ${name}Handler, which cadence also exports. '
      'Use a different name, for example Send$name.';
}

/// Gives the files and the next steps of the webhook of the provider [name], or a `Fail` if no provider has the name.
Checked<_Addition> _webhookAddition(String name, _Target target) {
  if (!_providers.contains(name)) {
    return _refused('no webhook for the provider $name. The providers are: ${_providers.join(', ')}.');
  }
  return Pass((
    files: {
      'lib/webhooks/stripe_webhook.dart': _stripeFile.replaceAll('YourDeps', target.deps),
      'test/webhooks/stripe_webhook_test.dart': _stripeTest.replaceAll('__package__', target.package),
    },
    next: [
      'Add the package, if the service does not have it: dart pub add cadence_webhooks',
      'Add the route to the routes of the app, with the signing secrets of the endpoint:',
      '  stripeWebhookRoute<${target.deps}>((deps) => deps.stripeWebhookSecrets),',
      'Add the job of the events to the jobs of the app, in App.build:',
      '  jobs: Jobs(registry: JobRegistry([processStripeEventJob<${target.deps}>()]), store: (deps) => <the job store>),',
      ..._jobNeeds,
    ],
  ));
}

/// Writes the [files] to the service in [directory]. Gives the exit code if a file is there already or a write fails.
int? _writeFiles(Directory directory, Map<String, String> files, {required StringSink out, required StringSink err}) {
  try {
    for (final path in files.keys) {
      if (File('${directory.path}/$path').existsSync()) {
        err.writeln('cadence add: the file $path is there already. The command does not write it again.');
        return exitProblem;
      }
    }
    for (final MapEntry(key: path, value: text) in files.entries) {
      File('${directory.path}/$path')
        ..createSync(recursive: true)
        ..writeAsStringSync(text);
      out.writeln('Wrote $path.');
    }
  } on Object catch (error) {
    err.writeln('cadence add: the files cannot be written: $error');
    return exitProblem;
  }
  return null;
}

/// Gives the type of the dependencies of the app of the service in [directory], or `null` if it is not clear.
///
/// The function reads `cadence.yaml`, and then the declaration of the app function in the [package]. It knows the
/// return types `Checked<SimpleApp<D>>` and `Checked<App<R, D>>`, also in a `Future`. This method does not throw.
Future<String?> dependenciesType(Directory directory, String package) async {
  if (await loadCadenceConfig(directory: directory) case Pass(value: CadenceConfig(:final app))) {
    final prefix = 'package:$package/';
    final library = '${app.library}';
    if (!library.startsWith(prefix)) return null;
    final File file = .new('${directory.path}/lib/${library.substring(prefix.length)}');
    try {
      final source = await file.readAsString();
      final match = RegExp(
        r'Checked<(?:SimpleApp<(\w+)>|App<\w+,\s*(\w+)>)>>?\s+'
        '${RegExp.escape(app.name)}'
        r'\s*[(<]',
      ).firstMatch(source);
      return match?[1] ?? match?[2];
    } on Object {
      return null;
    }
  }
  return null;
}

/// The classes of `cadence` with a name that ends with `Handler`. A job named `Job` gets the class `JobHandler`, the
/// same as a class of cadence, so the command refuses such a name.
const cadenceHandlerClasses = {
  'ActionHandler',
  'ApiHandler',
  'JobHandler',
  'OutboxRelayHandler',
  'ResourceHandler',
  'SocketHandler',
};
