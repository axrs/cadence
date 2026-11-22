# The project layout and the dev loop

The files that `cadence create` writes, what each one does, and the commands that you use each day: `cadence
check`, `cadence routes`, `cadence dev` and `dart test`. This page describes cadence 0.1, a pre-release.

The page uses the project of [the first service](first-service.md), `my_notes`.

## Two packages

A project is a [pub workspace](https://dart.dev/tools/pub/workspaces) with two packages:

- **`my_notes_contracts`** has the public contracts: the endpoints, the rules of the fields, and the contracts of
  the requests and the responses. A Dart client can depend on it. It has no handler and no store, and it never
  imports the service package.
- **`my_notes_service`** has the handlers, the stores, the dependencies and the app. It imports the contracts.

The split keeps the shape of the API apart from the code that serves it. A change to a handler never changes what a
client sees; a change to a contract shows in the snapshot test.

## The files

<!-- files: my_notes -->
| File | What it has |
|---|---|
| `pubspec.yaml` | The workspace, with the two packages |
| `pubspec_overrides.yaml` | With `--cadence-path` only: the paths of the packages of the checkout on this machine. Git ignores it |
| `analysis_options.yaml` | The lints of the project, and the plugin `cadence_lints` |
| `.github/workflows/ci.yaml` | A GitHub Actions workflow that runs `dart analyze`, `dart format`, `cadence check` and `dart test`. With `--cadence-path`, it first checks out cadence next to the project |
| `.gitignore` | The files that git ignores |
| `README.md` | How to run and check the service |
| `my_notes_contracts/pubspec.yaml` | The contracts package. It depends on `cadence_contract` only |
| `my_notes_contracts/lib/my_notes_contracts.dart` | The library that exports each contract |
| `my_notes_contracts/lib/notes/get_note.dart` | The endpoint `GetNote` and the contract of its request |
| `my_notes_contracts/lib/notes/note_rules.dart` | The rules of the fields of a note, for example the pattern of a note id |
| `my_notes_contracts/lib/notes/outgoing_note.dart` | The contract of the response: a note as the client sees it |
| `my_notes_service/pubspec.yaml` | The service package |
| `my_notes_service/cadence.yaml` | The functions that the `cadence` command uses |
| `my_notes_service/bin/server.dart` | Serves the app with shelf, without the `cadence` command |
| `my_notes_service/lib/my_notes_service.dart` | The library that exports the app |
| `my_notes_service/lib/build_my_notes_app.dart` | `buildMyNotesApp`: the routes, the unit of work and the policies of the app |
| `my_notes_service/lib/my_notes_deps.dart` | `MyNotesDeps`: the dependencies that the handlers get |
| `my_notes_service/lib/roots.dart` | The roots: `toolingRoot` for the commands, `devRoot` for `cadence dev` |
| `my_notes_service/lib/routes.dart` | `serviceRoutes`: the route of each handler |
| `my_notes_service/lib/notes/get_note_handler.dart` | The handler of `GetNote` |
| `my_notes_service/lib/notes/note.dart` | `Note`: a note as the service keeps it |
| `my_notes_service/lib/notes/note_store.dart` | `NoteStore` and `InMemoryNoteStore`, a store in memory |
| `my_notes_service/test/support/my_notes_app.dart` | The test fixture, `myNotesApp` |
| `my_notes_service/test/get_note_test.dart` | The tests of `GetNote` |
| `my_notes_service/test/contracts_test.dart` | The snapshot test of the contracts |
| `my_notes_service/test/contracts/v1.snapshot.json` | The snapshot of the contracts of version 1 |

`cadence create` writes the files one time. They are your files: no command writes them again.

## The app and its dependencies

`buildMyNotesApp` builds the app from a root. Each runtime and each command call it, so the app is the same on
your computer, in a test and in production. It does no I/O, and if the configuration is wrong it gives a `Fail`
with every issue.

The **root** is the set of long-lived objects, such as stores and clients. In the template, the root is also the
set of dependencies that the handlers get:

<!-- template: my_notes_service/lib/my_notes_deps.dart -->
```dart
/// The dependencies that the route factories get.
///
/// The service has no unit of work yet. Thus the root of the app is also the dependencies of each request. When
/// you add a database, give `App.build` a unit of work that binds the dependencies to each transaction.
final class MyNotesDeps {
  /// Makes the dependencies.
  const MyNotesDeps({required this.notes});

  /// Makes the dependencies of a test. Each store that you do not give is an empty store in memory.
  factory MyNotesDeps.fake({NoteStore? notes}) => MyNotesDeps(notes: notes ?? InMemoryNoteStore());

  /// The store of the notes.
  final NoteStore notes;
}
```

Each handler gets only what its route factory takes from the dependencies. There is no service locator. When you
add a handler, add its route to `serviceRoutes`:

<!-- template: my_notes_service/lib/routes.dart -->
```dart
/// All routes of the service. Add the route of each new handler here.
const serviceRoutes = <Route<Object?, MyNotesDeps>>[GetNoteHandler.route];
```

## cadence.yaml and the roots

`cadence.yaml` tells the `cadence` command where the app and the roots are:

<!-- template: my_notes_service/cadence.yaml -->
```yaml
# The configuration of the my_notes service for the `cadence` command.
app: package:my_notes_service/build_my_notes_app.dart#buildMyNotesApp
roots:
  tooling: package:my_notes_service/roots.dart#toolingRoot
  dev: package:my_notes_service/roots.dart#devRoot
```

- `app` is the function that builds the app.
- The file has no `namespace`. The namespace is `serviceNamespace` in `lib/build_my_notes_app.dart`, which
  `cadence create` sets to the name of the project. It takes the place of `cadence` in the names that a client
  sees, for example `my_notes.not_found` and `/_my_notes`. Each build of the app records it for `cadence trace`.
- `roots.tooling` makes the root of `cadence check`, `cadence routes` and the other commands that only read the
  app. It does no I/O, so the commands work without a database.
- `roots.dev` makes the root of `cadence dev`, with data to try.

The [reference](../reference/README.md) gives the other keys, for example `auth` and `jobs`.

## The test fixture

`test/support/my_notes_app.dart` makes the app of a test from the app that the service runs, with `MkApp.of`. A
test gives the dependencies that it needs, and the fixture gives a store in memory for the others. The test app
keeps the settings of the app, except the parts that a test replaces: the observability, the clock, the store of the
rate limits and the stores of the idempotency keys, the outbox and the jobs. See
[the options of `MkApp`](../testing/handlers.md#options):

<!-- template: my_notes_service/test/support/my_notes_app.dart -->
```dart
/// Makes an `MkApp` of the app that the service runs, from `buildMyNotesApp`.
///
/// The test app has each setting of the builder: the routes, the authenticator, the security and the namespace.
/// Thus a setting that you add to `buildMyNotesApp` is also in the tests. `MkApp.of` adds the parts of a test: the
/// logs, the clock, strict mode, and a fake store for each store that the routes need.
///
/// Each test starts with one call, for example `myNotesApp(dependencies: MyNotesDeps.fake(notes: store))`.
///
/// - [dependencies]: the default is `MyNotesDeps.fake()`, with an empty store in memory for each store.
MkApp<MyNotesDeps> myNotesApp({MyNotesDeps? dependencies}) =>
    MkApp.of(expectPass(buildMyNotesApp(dependencies ?? MyNotesDeps.fake())));
```

A test sends a request with `MkRequest` and checks the response with matchers such as `hasStatus` and `hasIssue`.
The request goes through the full request flow, in memory, with no server:

<!-- template: my_notes_service/test/get_note_test.dart -->
```dart
void main() {
  final app = myNotesApp(
    dependencies: MyNotesDeps.fake(
      notes: InMemoryNoteStore(const [Note(id: 'nte_1', title: 'Milk', text: 'Buy milk.')]),
    ),
  );

  test('200 with the note', () async {
    final res = await app.send(MkRequest.get('/notes/nte_1'));
    expect(res, allOf(hasStatus(200), hasContract(OutgoingNote.contract)));
    expect(res.data, {'id': 'nte_1', 'title': 'Milk', 'text': 'Buy milk.'});
  });

  test('404 if there is no note with the id', () async {
    expect(await app.send(MkRequest.get('/notes/nte_2')), hasProblem(status: 404));
  });

  test('422 if the id is not a note id', () async {
    expect(
      await app.send(MkRequest.get('/notes/lamp')),
      hasIssue(code: 'my_notes.invalid_format', pointer: '/path/noteId'),
    );
  });
}
```

The [testing](../testing/README.md) section describes the `Mk*` and `Fake*` kit.

## The dev loop

### cadence check

```sh
cadence check
```

The command builds the app with the tooling root, and writes every startup issue and lint. Then it compares the
contracts with `test/contracts/v1.snapshot.json`. It gives 0 if all is correct, and 1 if there is a problem. Run it
before each commit; the workflow of the project runs it on each push.

`analysis_options.yaml` turns on the plugin `cadence_lints`, so your IDE and `dart analyze` show the same rules while
you type, for example a `throw` in a handler. The first analysis compiles the plugin, which takes about 30 seconds.
Restart the analysis server after you change the plugins. The two contracts of the starter ignore
`prefer_generated_contracts`, because they show the long way on purpose. [Lint rules](../reference/lints.md) lists
each rule.

`cadence check --samples` also makes a sample request for each endpoint, and checks that the rules of each
contract of a response agree with its samples, as `expectRulesAgree` does. If a rule has a pattern with no
examples, the command tells you to give examples to the rule. See
[Rules that agree with their samples](../testing/contracts.md#rules-that-agree-with-their-samples).

### cadence routes

```sh
cadence routes
```

<!-- output: cadence routes -->
```text
METHOD  PATH                 ENDPOINT                AUTH  SCOPES  IDEMPOTENCY
GET     /notes/{noteId}      GetNote                 none  -       -
GET     /openapi.json        GetOpenApiDocument      none  -       -
GET     /openapi             GetOpenApiViewer        none  -       -
GET     /openapi/viewer.js   GetOpenApiViewerScript  none  -       -
GET     /openapi/viewer.css  GetOpenApiViewerStyles  none  -       -
```

The listing gives each route with its authentication, its scopes and its idempotency. `cadence routes --anonymous`
lists only the routes that a caller with no credentials can call.

### cadence dev and hot reload

```sh
cadence dev
```

The command serves the app on `localhost:8080` and watches each Dart file of the service, and of the `lib` folder of the
`_contracts` package. When you save a change:

- If the app builds, the new app serves the next request. The server does not restart.
- If the app does not build, the command writes the issues, and the old app continues to serve.
- If the code does not compile, the command writes the errors, and the old app continues to serve.

So you can edit a handler, save it, and send the request again.

### A database with Flyway

A project with a database starts from `cadence create my_notes --db postgres --cadence-path ~/cadence`. Its notes
are in Postgres, and its tests use the store in memory. With no `DATABASE_URL`, the service runs in memory, so it
needs no database and no container runtime. cadence does not change the schema of the database and does not start
it: other tools do that.

| File | What it does |
|---|---|
| `my_notes_service/migrations/V1__notes.sql` | Makes the table of the notes. To change the table, add a file with the next version |
| `my_notes_service/dev_data/R__welcome_note.sql` | Adds the first note, on the dev database only |
| `compose.yaml` | Starts Postgres, then runs Flyway on the two folders |

If you have Docker or Podman, start the database in the folder of the project, then the dev loop with its URL:

```sh
docker compose up -d
DATABASE_URL='postgresql://postgres:dev@127.0.0.1:5432/postgres?sslmode=disable' cadence dev
```

`docker compose down` stops the database. With no container runtime, use any Postgres, and apply the two folders
with the [Flyway command line](https://flywaydb.org): `flyway migrate -locations=filesystem:migrations,filesystem:dev_data`
in `my_notes_service`, with the URL, the user and the password of the database.

In production, apply `migrations` with Flyway before the new version of the service starts, and do not apply
`dev_data`.

A project on SQLite starts from `cadence create my_notes --db sqlite --cadence-path ~/cadence`. It has the same
folders, and its notes are in a SQLite file. Its tests make a new file with the two folders, so they need no
database server and no container runtime.

- Make the dev file with Flyway: `docker compose run --rm flyway` writes `my_notes_service/data/dev.db`. With no
  container runtime, run the Flyway command line with the URL `jdbc:sqlite:data/dev.db`.
- Start the dev loop on the file: `DATABASE_PATH=data/dev.db cadence dev` in `my_notes_service`.
- Run one process on a file. The writes of a request go one after the other, in that process only.

### dart test

```sh
dart test
```

The tests run in memory, so they are fast and need no server and no database. Run them in `my_notes_service`.

## Next

- [The tutorial](../tutorial/README.md): build a complete service, one step at a time.
- [Units of work, transactions and effects](../concepts/units-of-work.md): what to change when you add a database.
