# Dependencies, roots and configuration

Give the handlers their stores and clients, read the configuration of a service, and build the same app for the
server, the tests and the `cadence` command. This page describes cadence 0.1, a pre-release.

## When to use it

Every service has dependencies: a store, a clock, a client of another service. cadence has no service locator and
no container. The app chooses one value, `D`, that holds them,
and gives it to the factory of each route. The [architecture](../concepts/architecture.md#dependencies-r-and-d)
explains `R` and `D`; this page is the task: how to make the root, where the configuration comes from, and how the
roots differ for each runtime.

## Setup

Make one build function. It takes the root and the settings that differ between runtimes, and does no I/O:

<!-- sample: ../samples/lib/guides/dependencies.dart#build -->
```dart
/// Builds the app from the [root]. The runtimes, the tests and the `cadence` command all use this function.
///
/// The function does no I/O. `cadence check` and `cadence dev` give [auth] and [security].
Checked<SimpleApp<NotesDeps>> buildConfiguredApp(
  NotesDeps root, {
  Authenticator<NotesDeps>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
}) => App.build(
  routes: [Route.of(getNote, (deps) => GetNoteHandler(deps.notes))],
  root: root,
  work: const UnitOfWork.none(reason: 'the notes are in memory'),
  authenticator: auth,
  security: security,
);
```

Each factory, `(deps) => GetNoteHandler(deps.notes)`, gets the `D` of the request. With a unit of work that has a
transaction, `D` is the bound dependencies of that request: the stores in the transaction. With no unit of work,
`D` is the root. Read [units of work](../concepts/units-of-work.md) for `bind` and `unbound`.

Make one root function for each place that runs the app:

<!-- sample: ../samples/lib/guides/dependencies.dart#roots -->
```dart
/// Makes the root of the tooling commands, for example `cadence check`. It does no I/O.
NotesDeps toolingRoot() => (notes: NoteStore({}));

/// Makes the root of the server from the [environment].
///
/// A real root opens the database of `databaseUrl` here, and gives a `Fail` if it is not available.
Future<Checked<NotesDeps>> serverRoot(Map<String, String> environment) async =>
    NotesConfig.read(environment).map((config) => (notes: NoteStore({'nte_1': const Note('Buy milk')})));
```

| Root | Who calls it | I/O |
|---|---|---|
| The tooling root | `cadence check`, `cadence routes`, `cadence openapi` | None. The stores can be empty |
| The dev root | `cadence dev` | Local stores, for example a database in a container |
| The server root | `bin/server.dart`, or the handler of a Lambda function | The real stores |
| The test root | Each test, with `MkApp` | Fakes in memory |

Name the build function and the roots in `cadence.yaml`:

```yaml
app: package:notes_service/app.dart#buildNotesApp
roots:
  tooling: package:notes_service/app.dart#toolingRoot   # no I/O
  dev: package:notes_service/app.dart#devRoot           # can be async
auth:
  dev: package:notes_service/app.dart#devAuthenticator  # optional
```

The command calls the build function with the named argument `auth:`, so the function must accept it, also if the
app has no authentication.

## Configuration

Read the configuration in the root function, not in the build function and not in a handler. A rule reads the
environment as it reads a query: the values are texts, and each problem is an issue at `/config/<variable>`. See
[Configuration and secrets](configuration.md) for the sources, the secrets and AWS Lambda.

<!-- sample: ../samples/lib/guides/dependencies.dart#config -->
```dart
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

  /// The contract of the environment. The environment has other variables too, and the contract ignores them.
  static const contract = ConfigContract<NotesConfig>(name: 'NotesConfig', read: _read);

  static Checked<NotesConfig> _read(ObjectReader f) {
    final port = f.withDefault('PORT', const Integer(min: 1, max: 65535), 8080);
    final cursorKey = f.required('CURSOR_KEY', const TextRule(minLength: 32));
    final databaseUrl = f.optional('DATABASE_URL', const TextRule(minLength: 1));
    return f.build(() => NotesConfig(port: port.value, cursorKey: cursorKey.value, databaseUrl: databaseUrl.value));
  }

  /// Reads the configuration from the [environment], for example `Platform.environment`.
  ///
  /// The values are texts, so the contract changes `"8080"` to `8080`. If a value is not correct, the result is a
  /// `Fail` with each issue.
  static Checked<NotesConfig> read(Map<String, String> environment) => contract.parse(environment);
}
```

`NotesConfig.read(Platform.environment)` gives `Pass` with the configuration, or `Fail` with each issue at once, at
the name of the variable. A server that gets a `Fail` writes the issues and does not start.

## Options

| Choice | Default | What it does |
|---|---|---|
| The type of `D` | None | A class, a record or any other type. cadence never reads it |
| `R` and `D` differ | They are the same | `App.build<R, D>` with a unit of work that changes `R` into `D` for each request |
| `work:` | A warning if it is not there | The unit of work. `UnitOfWork.none(reason:)` says that there is no transaction |
| `roots.dev` | None | Without it, `cadence dev` does not start |
| `auth.dev` | Each caller is anonymous | The authenticator of `cadence dev` |

## Issues and statuses

`App.build` checks the routes and the settings before the app serves a request. It gives a `Fail` with every issue,
most at `/routes/<endpoint name>` or `/settings/<parameter>`, and `cadence check` writes them. Some examples:

| Issue | Where | When |
|---|---|---|
| `cadence.authentication_required` | `/routes/<name>` | A route needs a caller, and the app has no authenticator |
| `cadence.required` | `/routes/<name>` | A route has cursor paging, and the app has no cursor key |
| `cadence.required` (warning) | `/settings/work` | The app has no unit of work |
| `cadence.inconsistent` (warning) | `/routes/<name>` | A `TextRule` of the incoming contract has a `pattern` and no `maxLength` ([Contracts](../concepts/contracts.md#rules)) |
| `cadence.duplicate_item` | The root | Two routes have the same name, or the same method and path |

A warning does not stop the build. A configuration issue from a rule has the code of the rule, for example
`cadence.too_small` for a key that is too short, and the pointer of the variable, for example `/CURSOR_KEY`. None of
these issues is a response: they occur before the first request.

## Tests

The tests use the fakes, and check the configuration and the roots without a server:

<!-- sample: ../samples/test/dependencies_test.dart#test -->
```dart
void main() {
  test('the configuration reads the texts of the environment, with the defaults', () {
    final config = NotesConfig.read({'CURSOR_KEY': 'k' * 32, 'PORT': '9090', 'HOME': '/home/ana'}).valueOrNull!;
    expect((config.port, config.cursorKey.length, config.databaseUrl), (9090, 32, null));
    expect(NotesConfig.read({'CURSOR_KEY': 'k' * 32}).valueOrNull!.port, 8080);
  });

  test('a bad environment gives each issue at once, at the name of the variable', () {
    final issues = (NotesConfig.read({'PORT': 'eighty', 'CURSOR_KEY': 'short'}) as Fail<Object?>).issues;
    expect(
      {for (final issue in issues) issue.at.pointer: issue.kind.code},
      {'/config/PORT': 'cadence.type_mismatch', '/config/CURSOR_KEY': 'cadence.too_small'},
    );
  });

  test('the server root and the tooling root build the same app', () async {
    final root = (await serverRoot({'CURSOR_KEY': 'k' * 32})).valueOrNull!;
    expect(buildConfiguredApp(root), isA<Pass<Object?>>());
    expect(buildConfiguredApp(toolingRoot()), isA<Pass<Object?>>());
    expect(await serverRoot({}), isA<Fail<Object?>>());
  });
}
```

In a test of a handler, give `MkApp` the fake dependencies: `MkApp(routes: …, dependencies: (notes: NoteStore({})))`.
The [tutorial](../tutorial/step-01.md) does this in each step.

## Limits

- cadence does not read the environment and has no configuration files of its own. The root function reads them.
- One `D` for all routes. A route that needs only one store still gets the whole `D`; its factory takes what it
  needs.
- Interceptors see the root `R`, not the bound `D` of a request.

