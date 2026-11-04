/// The samples of the guide to dependencies, roots and configuration.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '../concepts/architecture.dart';

// #docregion config
/// The configuration of the notes service, from the environment.
final class NotesConfig {
  /// Makes the configuration.
  const NotesConfig({required this.port, required this.cursorKey, this.databaseUrl});

  /// The port of the server.
  final int port;

  /// The secret key of the cursors.
  final String cursorKey;

  /// The URL of the database, or `null` for the stores in memory.
  final String? databaseUrl;

  /// The rule of the environment. The environment has other variables too, so the rule is not strict.
  static const rule = ObjectRule<NotesConfig>(_read, strict: false);

  static Checked<NotesConfig> _read(ObjectReader f) {
    final port = f.withDefault('PORT', const Integer(min: 1, max: 65535), 8080);
    final cursorKey = f.required('CURSOR_KEY', const TextRule(minLength: 32));
    final databaseUrl = f.optional('DATABASE_URL', const TextRule(minLength: 1));
    return f.build(() => NotesConfig(port: port.value, cursorKey: cursorKey.value, databaseUrl: databaseUrl.value));
  }

  /// Reads the configuration from the [environment], for example `Platform.environment`.
  ///
  /// The values are texts, so the rule changes `"8080"` to `8080`. If a value is not correct, the result is a
  /// `Fail` with each issue.
  static Checked<NotesConfig> read(Map<String, String> environment) =>
      rule.parse(environment, context: const ParseContext(coercion: .fromText));
}
// #enddocregion config

// #docregion build
/// Builds the app from the [root]. The runtimes, the tests and the `cadence` command all use this function.
///
/// The function does no I/O. `cadence check` and `cadence dev` give [auth] and [security].
Checked<App<NotesDeps, NotesDeps>> buildConfiguredApp(
  NotesDeps root, {
  Authenticator<NotesDeps>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
}) => App.build<NotesDeps, NotesDeps>(
  routes: [Route.of(getNote, (deps) => GetNoteHandler(deps.notes))],
  root: root,
  work: const UnitOfWork.none(reason: 'the notes are in memory'),
  authenticator: auth,
  security: security,
);
// #enddocregion build

// #docregion roots
/// Makes the root of the tooling commands, for example `cadence check`. It does no I/O.
NotesDeps toolingRoot() => (notes: NoteStore({}));

/// Makes the root of the server from the [environment].
///
/// A real root opens the database of `databaseUrl` here, and gives a `Fail` if it is not available.
Future<Checked<NotesDeps>> serverRoot(Map<String, String> environment) async =>
    NotesConfig.read(environment).map((config) => (notes: NoteStore({'nte_1': const Note('Buy milk')})));
// #enddocregion roots
