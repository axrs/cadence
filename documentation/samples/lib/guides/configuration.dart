/// The samples of the guide to configuration and secrets.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cadence_shelf/cadence_shelf.dart';

import '../concepts/architecture.dart';

// #docregion contract
/// The values that the notes service reads at the start.
final class NotesConfig {
  /// Makes the configuration.
  const NotesConfig({required this.port, required this.databasePassword, required this.timeout, this.tags = const []});

  /// `PORT`: the port of the server.
  final int port;

  /// `DATABASE_PASSWORD`: a secret. Its `toString` gives `***`, and an issue does not show its value.
  final Secret<String> databasePassword;

  /// `TIMEOUT_MS`: the time limit of a call to the database.
  final Duration timeout;

  /// `TAGS`: a list with commas, for example `a,b`.
  final List<String> tags;

  /// The contract of the variables.
  static const contract = ConfigContract<NotesConfig>(name: 'NotesConfig', read: _read);

  static Checked<NotesConfig> _read(ObjectReader r) {
    final port = r.withDefault('PORT', const Integer(min: 0, max: 65535), 8080);
    final password = r.required('DATABASE_PASSWORD', const SecretField(TextRule(minLength: 8)));
    final timeout = r.withDefault('TIMEOUT_MS', const Integer(min: 1, max: 30000), 2000);
    final tags = r.withDefault('TAGS', const Many(TextRule(minLength: 1), csv: true), const <String>[]);
    return r.build(
      () => NotesConfig(
        port: port.value,
        databasePassword: password.value,
        timeout: Duration(milliseconds: timeout.value),
        tags: tags.value,
      ),
    );
  }
}
// #enddocregion contract

// #docregion shelf
/// Reads the configuration from the environment, then serves the notes on shelf.
///
/// If a variable is bad, `configOrExit` writes each issue and exits with 78. The server does not start.
Future<void> serveNotesOnShelf() {
  final config = configOrExit(NotesConfig.contract.parse(Platform.environment));
  return serveShelf<NotesDeps, NotesDeps>(
    () async => buildNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')}))),
    port: config.port,
  );
}
// #enddocregion shelf

// #docregion sources
/// Reads the configuration from the environment and from the secret `NOTES_SECRET_ID` of AWS Secrets Manager.
///
/// The secret is a JSON object, for example `{"DATABASE_PASSWORD": "..."}`. It comes after the environment, so a
/// key of the secret replaces a variable of the same name.
Future<Checked<NotesConfig>> loadNotesConfig(Map<String, String> environment) => loadConfig(
  NotesConfig.contract,
  sources: [
    ConfigSource.environment(environment),
    SecretsManagerSource(environment['NOTES_SECRET_ID'] ?? 'notes/prod', environment: environment),
  ],
);
// #enddocregion sources

// #docregion lambda
/// Serves the notes on Lambda. `init` reads the configuration one time for each execution environment.
///
/// If the secret is missing, or a value is bad, `init` gives a `Fail`. Then the runtime reports each issue to
/// `/runtime/init/error`, and the function does not take an invocation.
Future<Checked<void>> serveNotesWithSecrets(LambdaRuntime runtime, Map<String, String> environment) => runtime.serve(
  init: () => loadNotesConfig(environment).andThen(
    // A real store opens its connection with `config.databasePassword.value` and `config.timeout`.
    (config) => buildNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')}))),
  ),
  dispatch: Dispatch.byRouteKeyOrPath(),
);
// #enddocregion lambda
