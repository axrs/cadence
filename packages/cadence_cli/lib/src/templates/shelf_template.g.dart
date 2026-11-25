// GENERATED CODE. Do not change this file. Run tool/bundle_templates.dart to write it again.

import 'project_template.dart';

/// The version of `cadence_cli`, from its `pubspec.yaml`. `cadence --version` writes it.
const cliVersion = '0.10.0';

/// The template of a service on shelf, for `cadence create --runtime shelf`.
const shelfTemplate = ProjectTemplate('shelf', {
  '.github/workflows/ci.yaml': r'''
# Runs the checks of the __name__ service on each push and pull request.
#
# Each action is pinned by a full commit SHA, because a tag can move to other code. The comment gives the version.
name: ci

on:
  push:
  pull_request:

# The job only reads the repository.
permissions:
  contents: read

jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@11d5960a326750d5838078e36cf38b85af677262 # v4.4.0
        with:
          persist-credentials: false
      - uses: dart-lang/setup-dart@2286a0c042b44434fe26d292bbce8d34f7ec662b # v1.8.2
      - run: dart pub get
      - run: dart analyze
      - run: dart format --output=none --set-exit-if-changed .
      - run: dart pub global activate cadence_cli 0.10.0
      - run: cadence check
        working-directory: __name___service
      - run: dart test
        working-directory: __name___service
''',
  'README.md': r'''
# __name__

A cadence service, made with `cadence create`.

- `__name___contracts`: the public contracts. A client can use this package.
- `__name___service`: the handlers, the stores and the app.

## Run it

```sh
dart pub get
cd __name___service
dart run bin/server.dart       # serves on http://localhost:8080
curl http://localhost:8080/notes/nte_1
```

## Check it

```sh
cadence check                  # in __name___service: all startup issues, the lints and the snapshots
dart test                      # in __name___service
```

The files are yours. `cadence create` wrote them one time, and no command writes them again.
''',
  '__name___contracts/lib/__name___contracts.dart': r'''
/// The public contracts of the __name__ service.
library;

export 'notes/get_note.dart';
export 'notes/note_rules.dart';
export 'notes/outgoing_note.dart';
''',
  '__name___contracts/lib/notes/get_note.dart': r'''
/// The incoming contract and the endpoint of `GetNote`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'note_rules.dart';
import 'outgoing_note.dart';

/// A request for one note: the public id of the note.
// The starter writes this contract by hand, so that you see what the generator writes. For a new contract, use the
// generator.
// ignore: cadence_lints/prefer_generated_contracts
const incomingGetNote = RequestContract<String>(name: 'IncomingGetNote', read: _read);

Checked<String> _read(RequestReader r) {
  // A read gives a `Field`. If a read fails, the reader keeps the issue and continues.
  // Thus the response gives all the issues together.
  // `build` calls its function only if each read passed. Read `.value` only in that function.
  final noteId = r.path('noteId', NoteRules.id);
  return r.build(() => noteId.value);
}

/// `GET /notes/:noteId`: gets one note.
///
/// The handler gives `404` if there is no note with the id.
const getNote = Endpoint<String>.get(
  '/notes/:noteId',
  name: 'GetNote',
  incoming: incomingGetNote,
  authentication: Authentication.none,
  description: 'Fetch one note.',
  responses: {200: ResponseSpec.of(OutgoingNote.contract)},
  issues: {NotFound.info},
);
''',
  '__name___contracts/lib/notes/note_rules.dart': r'''
/// The rules of the fields of a note.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The rules of the fields of a note.
abstract final class NoteRules {
  /// The public id of a note, for example `nte_1`.
  static const id = TextRule(
    maxLength: 36,
    pattern: r'^nte_[a-z0-9]{1,32}$',
    patternName: 'note id',
    examples: ['nte_1'],
  );

  /// The title of a note: 1 to 200 characters.
  static const title = TextRule(minLength: 1, maxLength: 200, examples: ['Shopping']);

  /// The text of a note: 10 000 characters or fewer.
  static const text = TextRule(maxLength: 10000, examples: ['Milk, bread and tea.']);
}
''',
  '__name___contracts/lib/notes/outgoing_note.dart': r'''
/// The outgoing contract of a note.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'note_rules.dart';

/// A note in a response.
final class OutgoingNote {
  /// Makes the note.
  const OutgoingNote({required this.id, required this.title, required this.text});

  /// The public id of the note.
  final String id;

  /// The title of the note.
  final String title;

  /// The text of the note.
  final String text;

  /// The contract of a note.
  // The starter writes this contract by hand, so that you see what the generator writes. For a new contract, use the
  // generator.
  // ignore: cadence_lints/prefer_generated_contracts
  static const contract = Contract<OutgoingNote>(name: 'OutgoingNote', schema: ObjectRule(_read), toData: _toData);

  static Checked<OutgoingNote> _read(ObjectReader f) {
    final id = f.required('id', const Described(NoteRules.id, 'The public id of the note.'));
    final title = f.required('title', const Described(NoteRules.title, 'The title of the note.'));
    final text = f.required('text', const Described(NoteRules.text, 'The text of the note.'));
    return f.build(() => OutgoingNote(id: id.value, title: title.value, text: text.value));
  }

  static Object? _toData(OutgoingNote note) => {'id': note.id, 'title': note.title, 'text': note.text};

  @override
  bool operator ==(Object other) =>
      other is OutgoingNote && other.id == id && other.title == title && other.text == text;

  @override
  int get hashCode => Object.hash(id, title, text);

  @override
  String toString() => 'OutgoingNote($id, $title)';
}
''',
  '__name___contracts/pubspec.yaml': r'''
name: __name___contracts
description: The public contracts of the __name__ service.
publish_to: none

environment:
  sdk: ^3.11.0

resolution: workspace

dependencies:
  cadence_contract: ^0.12.0
''',
  '__name___service/bin/server.dart': r'''
/// Serves the __name__ service on a local machine.
///
/// Run `dart run bin/server.dart`. The server listens on `localhost:8080`. Set the environment variable `PORT` to
/// use a different port. Press Ctrl+C to stop the server.
library;

import 'dart:io';

import 'package:__name___service/__name___service.dart';
import 'package:cadence_shelf/cadence_shelf.dart';

Future<void> main() => serveShelf(
  () async => build__Name__App(devRoot()),
  port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
);
''',
  '__name___service/cadence.yaml': r'''
# The configuration of the __name__ service for the `cadence` command.
app: package:__name___service/build___name___app.dart#build__Name__App
roots:
  tooling: package:__name___service/roots.dart#toolingRoot
  dev: package:__name___service/roots.dart#devRoot
''',
  '__name___service/lib/__name___deps.dart': r'''
/// The dependencies of the handlers of the __name__ service.
library;

import 'notes/note_store.dart';

/// The dependencies that the route factories get.
///
/// The service has no unit of work yet. Thus the root of the app is also the dependencies of each request. When
/// you add a database, give `App.build` a unit of work that binds the dependencies to each transaction.
final class __Name__Deps {
  /// Makes the dependencies.
  const __Name__Deps({required this.notes});

  /// Makes the dependencies of a test. Each store that you do not give is an empty store in memory.
  factory __Name__Deps.fake({NoteStore? notes}) => __Name__Deps(notes: notes ?? InMemoryNoteStore());

  /// The store of the notes.
  final NoteStore notes;
}
''',
  '__name___service/lib/__name___service.dart': r'''
/// The handlers, the stores and the app of the __name__ service.
library;

export '__name___deps.dart';
export 'build___name___app.dart';
export 'notes/get_note_handler.dart';
export 'notes/note.dart';
export 'notes/note_store.dart';
export 'roots.dart';
export 'routes.dart';
''',
  '__name___service/lib/build___name___app.dart': r'''
/// The app of the __name__ service.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '__name___deps.dart';
import 'routes.dart';

/// The namespace of the service. It takes the place of `cadence` in the issue codes of the framework, the
/// OpenAPI extensions and the paths of `cadence dev`, for example `__name__.not_found`.
///
/// Change the namespace only here. `build__Name__App` gives it to `App.build` and to `openApiRoutes`. The tests,
/// the logs, the traces and the `cadence` command read it from the app.
const serviceNamespace = '__name__';

/// Builds the app of the service from the [root]. Each runtime and the `cadence` command use this function.
///
/// The function does no I/O. If the configuration has an error, the result is a `Fail` with all issues.
///
/// - [auth]: the authenticator. The routes of the template need none.
/// - [security]: the security policy. The default is strict.
/// - [logs]: the log policy. `cadence dev` gives a text log.
Checked<SimpleApp<__Name__Deps>> build__Name__App(
  __Name__Deps root, {
  Authenticator<__Name__Deps>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
  LogPolicy? logs,
}) => App.build(
  routes: [
    ...serviceRoutes,
    // The OpenAPI document is at `/openapi.json`, and a page that shows it in a browser is at `/openapi`.
    // To serve only the document, give `ui: .none`.
    ...openApiRoutes(serviceRoutes, title: '__name___service', namespace: serviceNamespace),
  ],
  root: root,
  work: const UnitOfWork.none(reason: 'the stores of the template are in memory'),
  authenticator: auth,
  security: security,
  observability: logs == null ? const Observability.stdout() : Observability(logs: logs),
  namespace: serviceNamespace,
);
''',
  '__name___service/lib/notes/get_note_handler.dart': r'''
/// The handler of `GetNote`.
library;

import 'package:__name___contracts/__name___contracts.dart';
import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '../__name___deps.dart';
import 'note_store.dart';

/// Gives one note.
///
/// If the store fails, the reply has the issues of the store. If there is no note with the id, the reply is `404`.
/// The handler does not throw.
///
/// This handler is a class, to show each part of a handler: the route, the function that gets the dependencies, and
/// `handle`. A short handler with no gates can also be a function with `Route.handle`. See the page Handlers.
final class GetNoteHandler extends ActionHandler<String> {
  /// Makes the handler with the store of the notes.
  GetNoteHandler(this._notes);

  final NoteStore _notes;

  /// The route of `GetNote`.
  static const route = Route<String, __Name__Deps>.of(getNote, _create);

  static GetNoteHandler _create(__Name__Deps deps) => GetNoteHandler(deps.notes);

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (await _notes.findById(incoming)) {
    Fail(:final issues) => Reply.reject(issues),
    Pass(value: null) => Reply.fail(NotFound('note', incoming)),
    Pass(value: final note?) => Reply.ok(
      OutgoingNote.contract.of(OutgoingNote(id: note.id, title: note.title, text: note.text)),
    ),
  };
}
''',
  '__name___service/lib/notes/note.dart': r'''
/// The model of a note.
library;

/// A note of the service.
final class Note {
  /// Makes the note.
  const Note({required this.id, required this.title, required this.text});

  /// The public id, for example `nte_1`.
  final String id;

  /// The title.
  final String title;

  /// The text.
  final String text;
}
''',
  '__name___service/lib/notes/note_store.dart': r'''
/// The store of the notes.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'note.dart';

/// Keeps the notes.
abstract interface class NoteStore {
  /// Gives the note with the [id], or `null` if there is no note with the id.
  ///
  /// If the store fails, the result is a `Fail`. This method does not throw.
  Future<Checked<Note?>> findById(String id);
}

/// A [NoteStore] in memory.
final class InMemoryNoteStore implements NoteStore {
  /// Makes the store with the [notes].
  InMemoryNoteStore([Iterable<Note> notes = const []]) : _notes = {for (final note in notes) note.id: note};

  final Map<String, Note> _notes;

  @override
  Future<Checked<Note?>> findById(String id) async => Pass(_notes[id]);
}
''',
  '__name___service/lib/roots.dart': r'''
/// The roots that `cadence.yaml` names for the `cadence` command.
library;

import '__name___deps.dart';
import 'notes/note.dart';
import 'notes/note_store.dart';

/// Makes the root of the tooling commands, for example `cadence check`. It does no I/O.
__Name__Deps toolingRoot() => __Name__Deps.fake();

/// Makes the root of `cadence dev` and of `bin/server.dart`: a store in memory with one note, `nte_1`.
__Name__Deps devRoot() => __Name__Deps(
  notes: InMemoryNoteStore(const [Note(id: 'nte_1', title: 'Welcome', text: 'This note comes from devRoot.')]),
);
''',
  '__name___service/lib/routes.dart': r'''
/// The routes of the __name__ service.
library;

import 'package:cadence/cadence.dart';

import '__name___deps.dart';
import 'notes/get_note_handler.dart';

/// All routes of the service. Add the route of each new handler here.
const serviceRoutes = <Route<Object?, __Name__Deps>>[GetNoteHandler.route];
''',
  '__name___service/pubspec.yaml': r'''
name: __name___service
description: The handlers, the stores and the app of the __name__ service.
publish_to: none

environment:
  sdk: ^3.11.0

resolution: workspace

dependencies:
  cadence: ^0.12.0
  cadence_contract: ^0.12.0
  cadence_shelf: ^0.12.0
  __name___contracts: any

dev_dependencies:
  cadence_test: ^0.12.0
  test: ^1.31.1
''',
  '__name___service/test/contracts/v1.snapshot.json': r'''
{
  "GetNote": {
    "method": "GET",
    "path": "/notes/:noteId",
    "incoming": {
      "name": "IncomingGetNote",
      "type": "request",
      "constraints": {
        "body": "none"
      },
      "children": {
        "path": {
          "type": "object",
          "constraints": {
            "required": [
              "noteId"
            ]
          },
          "children": {
            "noteId": {
              "type": "string",
              "constraints": {
                "maxLength": 36,
                "pattern": "^nte_[a-z0-9]{1,32}$",
                "patternName": "note id"
              },
              "examples": [
                "nte_1"
              ]
            }
          }
        }
      }
    },
    "responses": {
      "200": {
        "body": {
          "name": "OutgoingNote",
          "type": "object",
          "constraints": {
            "required": [
              "id",
              "title",
              "text"
            ]
          },
          "children": {
            "id": {
              "type": "string",
              "constraints": {
                "maxLength": 36,
                "pattern": "^nte_[a-z0-9]{1,32}$",
                "patternName": "note id"
              },
              "description": "The public id of the note.",
              "examples": [
                "nte_1"
              ]
            },
            "title": {
              "type": "string",
              "constraints": {
                "minLength": 1,
                "maxLength": 200
              },
              "description": "The title of the note.",
              "examples": [
                "Shopping"
              ]
            },
            "text": {
              "type": "string",
              "constraints": {
                "maxLength": 10000
              },
              "description": "The text of the note.",
              "examples": [
                "Milk, bread and tea."
              ]
            }
          }
        }
      }
    }
  }
}
''',
  '__name___service/test/contracts_test.dart': r'''
import 'package:__name___service/__name___service.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  test('the contracts of the service agree with the snapshot in test/contracts', () {
    // The check reads the routes, the versions and the namespace from the app, the same as `cadence check`.
    expectAppSnapshots(expectPass(build__Name__App(toolingRoot())));
  });
}
''',
  '__name___service/test/get_note_test.dart': r'''
import 'package:__name___contracts/__name___contracts.dart';
import 'package:__name___service/__name___service.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/__name___app.dart';

void main() {
  final app = __nameCamel__App(
    dependencies: __Name__Deps.fake(notes: InMemoryNoteStore(const [Note(id: 'nte_1', title: 'Milk', text: 'Buy milk.')])),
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
    expect(await app.send(MkRequest.get('/notes/lamp')), hasIssue(code: '__name__.invalid_format', pointer: '/path/noteId'));
  });
}
''',
  '__name___service/test/support/__name___app.dart': r'''
/// The test fixture of the __name__ service.
library;

import 'package:__name___service/__name___service.dart';
import 'package:cadence_test/cadence_test.dart';

/// Makes an `MkApp` of the app that the service runs, from `build__Name__App`.
///
/// The test app has each setting of the builder: the routes, the authenticator, the security and the namespace.
/// Thus a setting that you add to `build__Name__App` is also in the tests. `MkApp.of` adds the parts of a test: the
/// logs, the clock, strict mode, and a fake store for each store that the routes need.
///
/// Each test starts with one call, for example `__nameCamel__App(dependencies: __Name__Deps.fake(notes: store))`.
///
/// - [dependencies]: the default is `__Name__Deps.fake()`, with an empty store in memory for each store.
MkApp<__Name__Deps> __nameCamel__App({__Name__Deps? dependencies}) =>
    MkApp.of(expectPass(build__Name__App(dependencies ?? __Name__Deps.fake())));
''',
  'analysis_options.yaml': r'''
# The analysis options of the __name__ service.
analyzer:
  language:
    strict-casts: true
    strict-inference: true
    strict-raw-types: true

formatter:
  page_width: 120

# The rules of cadence, for example no `throw` in a handler. The IDE shows them while you type.
# Restart the analysis server after you change the plugins.
plugins:
  cadence_lints:
    version: ^0.3.0
''',
  'gitignore': r'''
.dart_tool/
build/
''',
  'pubspec.yaml': r'''
name: __name___workspace
description: The workspace of the __name__ service.
publish_to: none

environment:
  sdk: ^3.11.0

workspace:
  - __name___contracts
  - __name___service
''',
});

/// The template of a service on shelf with Postgres, for `cadence create --db postgres`.
const shelfPostgresTemplate = ProjectTemplate('shelf', {
  '.github/workflows/ci.yaml': r'''
# Runs the checks of the __name__ service on each push and pull request.
#
# Each action is pinned by a full commit SHA, because a tag can move to other code. The comment gives the version.
name: ci

on:
  push:
  pull_request:

# The job only reads the repository.
permissions:
  contents: read

jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@11d5960a326750d5838078e36cf38b85af677262 # v4.4.0
        with:
          persist-credentials: false
      - uses: dart-lang/setup-dart@2286a0c042b44434fe26d292bbce8d34f7ec662b # v1.8.2
      - run: dart pub get
      - run: dart analyze
      - run: dart format --output=none --set-exit-if-changed .
      - run: dart pub global activate cadence_cli 0.10.0
      - run: cadence check
        working-directory: __name___service
      - run: dart test
        working-directory: __name___service
''',
  'README.md': r'''
# __name__

A cadence service, made with `cadence create`.

- `__name___contracts`: the public contracts. A client can use this package.
- `__name___service`: the handlers, the stores and the app.

## Run it

```sh
dart pub get
cd __name___service
dart run bin/server.dart       # serves on http://localhost:8080
curl http://localhost:8080/notes/nte_1
```

## Check it

```sh
cadence check                  # in __name___service: all startup issues, the lints and the snapshots
dart test                      # in __name___service
```

The files are yours. `cadence create` wrote them one time, and no command writes them again.
''',
  '__name___contracts/lib/__name___contracts.dart': r'''
/// The public contracts of the __name__ service.
library;

export 'notes/get_note.dart';
export 'notes/note_rules.dart';
export 'notes/outgoing_note.dart';
''',
  '__name___contracts/lib/notes/get_note.dart': r'''
/// The incoming contract and the endpoint of `GetNote`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'note_rules.dart';
import 'outgoing_note.dart';

/// A request for one note: the public id of the note.
// The starter writes this contract by hand, so that you see what the generator writes. For a new contract, use the
// generator.
// ignore: cadence_lints/prefer_generated_contracts
const incomingGetNote = RequestContract<String>(name: 'IncomingGetNote', read: _read);

Checked<String> _read(RequestReader r) {
  // A read gives a `Field`. If a read fails, the reader keeps the issue and continues.
  // Thus the response gives all the issues together.
  // `build` calls its function only if each read passed. Read `.value` only in that function.
  final noteId = r.path('noteId', NoteRules.id);
  return r.build(() => noteId.value);
}

/// `GET /notes/:noteId`: gets one note.
///
/// The handler gives `404` if there is no note with the id.
const getNote = Endpoint<String>.get(
  '/notes/:noteId',
  name: 'GetNote',
  incoming: incomingGetNote,
  authentication: Authentication.none,
  description: 'Fetch one note.',
  responses: {200: ResponseSpec.of(OutgoingNote.contract)},
  issues: {NotFound.info},
);
''',
  '__name___contracts/lib/notes/note_rules.dart': r'''
/// The rules of the fields of a note.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The rules of the fields of a note.
abstract final class NoteRules {
  /// The public id of a note, for example `nte_1`.
  static const id = TextRule(
    maxLength: 36,
    pattern: r'^nte_[a-z0-9]{1,32}$',
    patternName: 'note id',
    examples: ['nte_1'],
  );

  /// The title of a note: 1 to 200 characters.
  static const title = TextRule(minLength: 1, maxLength: 200, examples: ['Shopping']);

  /// The text of a note: 10 000 characters or fewer.
  static const text = TextRule(maxLength: 10000, examples: ['Milk, bread and tea.']);
}
''',
  '__name___contracts/lib/notes/outgoing_note.dart': r'''
/// The outgoing contract of a note.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'note_rules.dart';

/// A note in a response.
final class OutgoingNote {
  /// Makes the note.
  const OutgoingNote({required this.id, required this.title, required this.text});

  /// The public id of the note.
  final String id;

  /// The title of the note.
  final String title;

  /// The text of the note.
  final String text;

  /// The contract of a note.
  // The starter writes this contract by hand, so that you see what the generator writes. For a new contract, use the
  // generator.
  // ignore: cadence_lints/prefer_generated_contracts
  static const contract = Contract<OutgoingNote>(name: 'OutgoingNote', schema: ObjectRule(_read), toData: _toData);

  static Checked<OutgoingNote> _read(ObjectReader f) {
    final id = f.required('id', const Described(NoteRules.id, 'The public id of the note.'));
    final title = f.required('title', const Described(NoteRules.title, 'The title of the note.'));
    final text = f.required('text', const Described(NoteRules.text, 'The text of the note.'));
    return f.build(() => OutgoingNote(id: id.value, title: title.value, text: text.value));
  }

  static Object? _toData(OutgoingNote note) => {'id': note.id, 'title': note.title, 'text': note.text};

  @override
  bool operator ==(Object other) =>
      other is OutgoingNote && other.id == id && other.title == title && other.text == text;

  @override
  int get hashCode => Object.hash(id, title, text);

  @override
  String toString() => 'OutgoingNote($id, $title)';
}
''',
  '__name___contracts/pubspec.yaml': r'''
name: __name___contracts
description: The public contracts of the __name__ service.
publish_to: none

environment:
  sdk: ^3.11.0

resolution: workspace

dependencies:
  cadence_contract: ^0.12.0
''',
  '__name___service/bin/server.dart': r'''
/// Serves the __name__ service on a local machine.
///
/// Run `dart run bin/server.dart`. The server listens on `localhost:8080`. Set the environment variable `PORT` to
/// use a different port. Set `DATABASE_URL` to keep the notes in Postgres. Press Ctrl+C to stop the server.
library;

import 'dart:io';

import 'package:__name___service/__name___service.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';

Future<void> main() => serveShelf(
  () async => switch (await devRoot()) {
    Fail(:final issues) => Fail(issues),
    Pass(:final value) => build__Name__App(value),
  },
  port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
);
''',
  '__name___service/cadence.yaml': r'''
# The configuration of the __name__ service for the `cadence` command.
app: package:__name___service/build___name___app.dart#build__Name__App
roots:
  tooling: package:__name___service/roots.dart#toolingRoot
  dev: package:__name___service/roots.dart#devRoot
''',
  '__name___service/dev_data/R__welcome_note.sql': r'''
-- The data of the dev database only. `compose.yaml` gives this folder to Flyway; a production database does not get it.
-- Flyway applies a file that starts with R__ again each time that the file changes.
INSERT INTO notes (note_id, title, body)
VALUES ('nte_1', 'Welcome', 'This note comes from dev_data.')
ON CONFLICT (note_id) DO NOTHING;
''',
  '__name___service/lib/__name___deps.dart': r'''
/// The dependencies of the handlers of the __name__ service.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_sql/cadence_sql.dart';

import 'notes/note_store.dart';
import 'notes/pg_note_store.dart';

/// The dependencies that the route factories get. They are also the root of the app.
///
/// A root with a [pool] uses Postgres. The unit of work of the app begins a transaction for each request, and
/// [__Name__Deps.bound] gives the stores of that transaction. A root with no [pool] has its stores in memory, and
/// each request uses the root.
final class __Name__Deps {
  /// Makes the dependencies.
  const __Name__Deps({required this.notes, this.pool});

  /// Makes the dependencies of a test. Each store that you do not give is an empty store in memory.
  factory __Name__Deps.fake({NoteStore? notes}) => __Name__Deps(notes: notes ?? InMemoryNoteStore());

  /// Makes the root on the Postgres [pool]. A request with no transaction uses its stores.
  factory __Name__Deps.postgres(PgPool pool) => __Name__Deps(notes: PgNoteStore.unbound(pool), pool: pool);

  /// Makes the dependencies of a request in the transaction [tx] of the [root].
  factory __Name__Deps.bound(__Name__Deps root, PgTx tx, Work<__Name__Deps> work) =>
      __Name__Deps(notes: PgNoteStore(tx, work: work), pool: root.pool);

  /// The store of the notes.
  final NoteStore notes;

  /// The pool of Postgres connections, or `null` if the stores are in memory.
  final PgPool? pool;
}
''',
  '__name___service/lib/__name___service.dart': r'''
/// The handlers, the stores and the app of the __name__ service.
library;

export '__name___deps.dart';
export 'build___name___app.dart';
export 'notes/get_note_handler.dart';
export 'notes/note.dart';
export 'notes/note_store.dart';
export 'notes/pg_note_store.dart';
export 'roots.dart';
export 'routes.dart';
''',
  '__name___service/lib/build___name___app.dart': r'''
/// The app of the __name__ service.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sql/cadence_sql.dart';

import '__name___deps.dart';
import 'routes.dart';

/// The namespace of the service. It takes the place of `cadence` in the issue codes of the framework, the
/// OpenAPI extensions and the paths of `cadence dev`, for example `__name__.not_found`.
///
/// This is the only place that gives the namespace. Each build of the app records it for the `cadence` command.
const serviceNamespace = '__name__';

/// Builds the app of the service from the [root]. Each runtime and the `cadence` command use this function.
///
/// The function does no I/O. If the configuration has an error, the result is a `Fail` with all issues.
///
/// - [auth]: the authenticator. The routes of the template need none.
/// - [security]: the security policy. The default is strict.
/// - [logs]: the log policy. `cadence dev` gives a text log.
Checked<SimpleApp<__Name__Deps>> build__Name__App(
  __Name__Deps root, {
  Authenticator<__Name__Deps>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
  LogPolicy? logs,
}) => App.build(
  routes: [
    ...serviceRoutes,
    // The OpenAPI document is at `/openapi.json`, and a page that shows it in a browser is at `/openapi`.
    // To serve only the document, give `ui: .none`.
    ...openApiRoutes(serviceRoutes, title: '__name___service', namespace: serviceNamespace),
  ],
  root: root,
  work: const __Name__UnitOfWork(),
  authenticator: auth,
  security: security,
  observability: logs == null ? const Observability.stdout() : Observability(logs: logs),
  namespace: serviceNamespace,
);

/// The unit of work of the service: one Postgres transaction for each request.
///
/// If the root has no pool, the stores are in memory, and the work of each request uses the root.
final class __Name__UnitOfWork implements UnitOfWork<__Name__Deps, __Name__Deps> {
  /// Makes the unit of work.
  const __Name__UnitOfWork();

  static final _memory = TransactionUnitOfWork<__Name__Deps, __Name__Deps, __Name__Deps>(
    begin: (root, options) async => Pass(root),
    bind: (root, transaction, work) => root,
    commit: (transaction) async => const Pass(null),
    rollback: (transaction) async => const Pass(null),
    unbound: (root) => root,
  );

  static final _postgres = PgUnitOfWork<__Name__Deps, __Name__Deps, PgTx>(
    begin: (root, options) => root.pool!.begin(options),
    bind: __Name__Deps.bound,
    commit: (tx) => tx.commit(),
    rollback: (tx) => tx.rollback(),
    unbound: (root) => root,
  );

  @override
  Future<Checked<Work<__Name__Deps>>> begin(
    __Name__Deps root, {
    required String requestId,
    WorkOptions options = const WorkOptions(),
  }) => (root.pool == null ? _memory : _postgres).begin(root, requestId: requestId, options: options);

  @override
  RetryPolicy get retry => const RetryPolicy();

  @override
  __Name__Deps Function(__Name__Deps root) get unbound => (root) => root;
}
''',
  '__name___service/lib/notes/get_note_handler.dart': r'''
/// The handler of `GetNote`.
library;

import 'package:__name___contracts/__name___contracts.dart';
import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '../__name___deps.dart';
import 'note_store.dart';

/// Gives one note.
///
/// If the store fails, the reply has the issues of the store. If there is no note with the id, the reply is `404`.
/// The handler does not throw.
///
/// This handler is a class, to show each part of a handler: the route, the function that gets the dependencies, and
/// `handle`. A short handler with no gates can also be a function with `Route.handle`. See the page Handlers.
final class GetNoteHandler extends ActionHandler<String> {
  /// Makes the handler with the store of the notes.
  GetNoteHandler(this._notes);

  final NoteStore _notes;

  /// The route of `GetNote`.
  static const route = Route<String, __Name__Deps>.of(getNote, _create);

  static GetNoteHandler _create(__Name__Deps deps) => GetNoteHandler(deps.notes);

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (await _notes.findById(incoming)) {
    Fail(:final issues) => Reply.reject(issues),
    Pass(value: null) => Reply.fail(NotFound('note', incoming)),
    Pass(value: final note?) => Reply.ok(
      OutgoingNote.contract.of(OutgoingNote(id: note.id, title: note.title, text: note.text)),
    ),
  };
}
''',
  '__name___service/lib/notes/note.dart': r'''
/// The model of a note.
library;

/// A note of the service.
final class Note {
  /// Makes the note.
  const Note({required this.id, required this.title, required this.text});

  /// The public id, for example `nte_1`.
  final String id;

  /// The title.
  final String title;

  /// The text.
  final String text;
}
''',
  '__name___service/lib/notes/note_store.dart': r'''
/// The store of the notes.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'note.dart';

/// Keeps the notes.
abstract interface class NoteStore {
  /// Gives the note with the [id], or `null` if there is no note with the id.
  ///
  /// If the store fails, the result is a `Fail`. This method does not throw.
  Future<Checked<Note?>> findById(String id);
}

/// A [NoteStore] in memory.
final class InMemoryNoteStore implements NoteStore {
  /// Makes the store with the [notes].
  InMemoryNoteStore([Iterable<Note> notes = const []]) : _notes = {for (final note in notes) note.id: note};

  final Map<String, Note> _notes;

  @override
  Future<Checked<Note?>> findById(String id) async => Pass(_notes[id]);
}
''',
  '__name___service/lib/notes/pg_note_store.dart': r'''
/// The store of the notes on Postgres.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sql/cadence_sql.dart';
import 'package:postgres/postgres.dart' show ResultRow, Sql;

import 'note.dart';
import 'note_store.dart';

/// A [NoteStore] in the table `notes` of a Postgres database.
///
/// The file `migrations/V1__notes.sql` makes the table. Apply it with Flyway before the first request.
final class PgNoteStore implements NoteStore {
  /// Makes a store in the transaction [tx] of a request.
  ///
  /// If you give [work], the store calls `work.check()` before each call.
  PgNoteStore(PgTx this.tx, {Work<Object?>? work}) : _pool = null, _work = work;

  /// Makes a store with no transaction. Each call runs in a short transaction of its own, from the [pool].
  PgNoteStore.unbound(PgPool pool) : tx = null, _pool = pool, _work = null;

  /// The transaction of the request, or `null` for a store with no transaction.
  final PgTx? tx;

  final PgPool? _pool;
  final Work<Object?>? _work;

  static final _findById = Sql.named('SELECT note_id, title, body FROM notes WHERE note_id = @id');

  @override
  Future<Checked<Note?>> findById(String id) => _run(
    (tx) async => (await tx.execute(_findById, parameters: {'id': id})).map(
      (rows) => rows.isEmpty ? null : _read(rows.single),
    ),
  );

  Note _read(ResultRow row) => Note(id: row[0]! as String, title: row[1]! as String, text: row[2]! as String);

  Future<Checked<T>> _run<T>(Future<Checked<T>> Function(PgTx tx) body) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    if (tx case final tx?) return body(tx);
    switch (await _pool!.begin(const WorkOptions(readOnly: true))) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final own):
        final result = await body(own);
        await own.rollback();
        return result;
    }
  }
}
''',
  '__name___service/lib/roots.dart': r'''
/// The roots that `cadence.yaml` names for the `cadence` command.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sql/cadence_sql.dart';
import 'package:postgres/postgres.dart' show Pool;

import '__name___deps.dart';
import 'notes/note.dart';
import 'notes/note_store.dart';

/// Makes the root of the tooling commands, for example `cadence check`. It does no I/O.
__Name__Deps toolingRoot() => __Name__Deps.fake();

/// The note that [devRoot] adds.
const _welcome = Note(id: 'nte_1', title: 'Welcome', text: 'This note comes from devRoot.');

/// Makes the root of `cadence dev` and of `bin/server.dart`, with one note, `nte_1`.
///
/// If the environment variable `DATABASE_URL` has a value, the root uses that Postgres database. The root does not
/// change the database. Apply the files of `migrations` and `dev_data` with Flyway, or with an other migration tool,
/// before the start. If you have Docker or Podman, `compose.yaml` does this. If `DATABASE_URL` has no value, the store
/// is in memory.
///
/// If the database is not available, the result is a `Fail`. This function does not throw.
Future<Checked<__Name__Deps>> devRoot() async {
  final url = Platform.environment['DATABASE_URL'];
  if (url == null || url.isEmpty) return Pass(__Name__Deps(notes: InMemoryNoteStore(const [_welcome])));
  final PgPool pool;
  try {
    pool = PgPool(Pool<Object?>.withUrl(url));
  } on Object catch (error, stackTrace) {
    return Fail(Issues.single(Unexpected(error, stackTrace)));
  }
  // Open one connection, so that a wrong URL or a database that is not there stops the start.
  switch (await pool.begin(const WorkOptions(readOnly: true), lazy: false)) {
    case Fail(:final issues):
      await pool.close();
      return Fail(issues);
    case Pass(value: final tx):
      await tx.rollback();
  }
  return Pass(__Name__Deps.postgres(pool));
}
''',
  '__name___service/lib/routes.dart': r'''
/// The routes of the __name__ service.
library;

import 'package:cadence/cadence.dart';

import '__name___deps.dart';
import 'notes/get_note_handler.dart';

/// All routes of the service. Add the route of each new handler here.
const serviceRoutes = <Route<Object?, __Name__Deps>>[GetNoteHandler.route];
''',
  '__name___service/migrations/V1__notes.sql': r'''
-- The table of the notes. Flyway applies each file of this folder once, in the sequence of its version.
-- To change the table, add a new file with the next version, for example V2__note_tags.sql. Do not change this file.
CREATE TABLE notes (
  note_id text PRIMARY KEY,
  title text NOT NULL,
  body text NOT NULL
);
''',
  '__name___service/pubspec.yaml': r'''
name: __name___service
description: The handlers, the stores and the app of the __name__ service.
publish_to: none

environment:
  sdk: ^3.11.0

resolution: workspace

dependencies:
  cadence: ^0.12.0
  cadence_contract: ^0.12.0
  cadence_shelf: ^0.12.0
  cadence_sql: ^0.5.0
  __name___contracts: any
  postgres: ^3.5.0

dev_dependencies:
  cadence_test: ^0.12.0
  test: ^1.31.1
''',
  '__name___service/test/contracts/v1.snapshot.json': r'''
{
  "GetNote": {
    "method": "GET",
    "path": "/notes/:noteId",
    "incoming": {
      "name": "IncomingGetNote",
      "type": "request",
      "constraints": {
        "body": "none"
      },
      "children": {
        "path": {
          "type": "object",
          "constraints": {
            "required": [
              "noteId"
            ]
          },
          "children": {
            "noteId": {
              "type": "string",
              "constraints": {
                "maxLength": 36,
                "pattern": "^nte_[a-z0-9]{1,32}$",
                "patternName": "note id"
              },
              "examples": [
                "nte_1"
              ]
            }
          }
        }
      }
    },
    "responses": {
      "200": {
        "body": {
          "name": "OutgoingNote",
          "type": "object",
          "constraints": {
            "required": [
              "id",
              "title",
              "text"
            ]
          },
          "children": {
            "id": {
              "type": "string",
              "constraints": {
                "maxLength": 36,
                "pattern": "^nte_[a-z0-9]{1,32}$",
                "patternName": "note id"
              },
              "description": "The public id of the note.",
              "examples": [
                "nte_1"
              ]
            },
            "title": {
              "type": "string",
              "constraints": {
                "minLength": 1,
                "maxLength": 200
              },
              "description": "The title of the note.",
              "examples": [
                "Shopping"
              ]
            },
            "text": {
              "type": "string",
              "constraints": {
                "maxLength": 10000
              },
              "description": "The text of the note.",
              "examples": [
                "Milk, bread and tea."
              ]
            }
          }
        }
      }
    }
  }
}
''',
  '__name___service/test/contracts_test.dart': r'''
import 'package:__name___service/__name___service.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  test('the contracts of the service agree with the snapshot in test/contracts', () {
    // The check reads the routes, the versions and the namespace from the app, the same as `cadence check`.
    expectAppSnapshots(expectPass(build__Name__App(toolingRoot())));
  });
}
''',
  '__name___service/test/get_note_test.dart': r'''
import 'package:__name___contracts/__name___contracts.dart';
import 'package:__name___service/__name___service.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/__name___app.dart';

void main() {
  final app = __nameCamel__App(
    dependencies: __Name__Deps.fake(notes: InMemoryNoteStore(const [Note(id: 'nte_1', title: 'Milk', text: 'Buy milk.')])),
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
    expect(await app.send(MkRequest.get('/notes/lamp')), hasIssue(code: '__name__.invalid_format', pointer: '/path/noteId'));
  });
}
''',
  '__name___service/test/pg_note_store_test.dart': r'''
import 'dart:io';

import 'package:__name___service/__name___service.dart';
import 'package:cadence_sql/cadence_sql.dart';
import 'package:postgres/postgres.dart' show Pool;
import 'package:test/test.dart';

/// The URL of a database that has the files of `migrations` and `dev_data`. If you do not give a URL, the test does not
/// run. For example, run `docker compose up -d` in the folder of the project, and give the URL of `compose.yaml`.
final _url = Platform.environment['DATABASE_URL'] ?? '';

void main() {
  test(
    'PgNoteStore finds the note of dev_data, and gives null for an other id',
    () async {
      final pool = PgPool(Pool<Object?>.withUrl(_url));
      addTearDown(pool.close);
      final store = PgNoteStore.unbound(pool);
      final found = (await store.findById('nte_1')).valueOrNull;
      expect((found?.title, found?.text), ('Welcome', 'This note comes from dev_data.'));
      expect((await store.findById('nte_missing')).valueOrNull, isNull);
    },
    skip: _url.isEmpty ? 'Set DATABASE_URL to run the test on Postgres.' : false,
  );
}
''',
  '__name___service/test/support/__name___app.dart': r'''
/// The test fixture of the __name__ service.
library;

import 'package:__name___service/__name___service.dart';
import 'package:cadence_test/cadence_test.dart';

/// Makes an `MkApp` of the app that the service runs, from `build__Name__App`.
///
/// The test app has each setting of the builder: the routes, the authenticator, the security and the namespace.
/// Thus a setting that you add to `build__Name__App` is also in the tests. `MkApp.of` adds the parts of a test: the
/// logs, the clock, strict mode, and a fake store for each store that the routes need.
///
/// Each test starts with one call, for example `__nameCamel__App(dependencies: __Name__Deps.fake(notes: store))`.
///
/// - [dependencies]: the default is `__Name__Deps.fake()`, with an empty store in memory for each store.
MkApp<__Name__Deps> __nameCamel__App({__Name__Deps? dependencies}) =>
    MkApp.of(expectPass(build__Name__App(dependencies ?? __Name__Deps.fake())));
''',
  'analysis_options.yaml': r'''
# The analysis options of the __name__ service.
analyzer:
  language:
    strict-casts: true
    strict-inference: true
    strict-raw-types: true

formatter:
  page_width: 120

# The rules of cadence, for example no `throw` in a handler. The IDE shows them while you type.
# Restart the analysis server after you change the plugins.
plugins:
  cadence_lints:
    version: ^0.3.0
''',
  'compose.yaml': r'''
# A database for the dev loop, if you have Docker or Podman. The service does not need this file: it runs in memory
# with no database, and it can use any Postgres with the files of `migrations` applied.
# In this folder, run `docker compose up -d`, or `podman compose up -d`.
# 1. Postgres starts on 127.0.0.1:5432.
# 2. Flyway applies the files of `__name___service/migrations`, then of `__name___service/dev_data`.
# Then give the database to the service:
#   DATABASE_URL=postgresql://postgres:dev@127.0.0.1:5432/postgres?sslmode=disable
# Use this password on your computer only.
services:
  postgres:
    image: postgres:17-alpine
    environment:
      POSTGRES_PASSWORD: dev
    ports:
      - 127.0.0.1:5432:5432
    healthcheck:
      test: [CMD, pg_isready, --username, postgres]
      interval: 1s
      retries: 30

  flyway:
    image: flyway/flyway:11
    command: migrate
    environment:
      FLYWAY_URL: jdbc:postgresql://postgres:5432/postgres
      FLYWAY_USER: postgres
      FLYWAY_PASSWORD: dev
      FLYWAY_LOCATIONS: filesystem:/flyway/migrations,filesystem:/flyway/dev_data
    volumes:
      - ./__name___service/migrations:/flyway/migrations:ro
      - ./__name___service/dev_data:/flyway/dev_data:ro
    depends_on:
      postgres:
        condition: service_healthy
''',
  'gitignore': r'''
.dart_tool/
build/
''',
  'pubspec.yaml': r'''
name: __name___workspace
description: The workspace of the __name__ service.
publish_to: none

environment:
  sdk: ^3.11.0

workspace:
  - __name___contracts
  - __name___service
''',
});

/// The template of a service on shelf with SQLite, for `cadence create --db sqlite`.
const shelfSqliteTemplate = ProjectTemplate('shelf', {
  '.github/workflows/ci.yaml': r'''
# Runs the checks of the __name__ service on each push and pull request.
#
# Each action is pinned by a full commit SHA, because a tag can move to other code. The comment gives the version.
name: ci

on:
  push:
  pull_request:

# The job only reads the repository.
permissions:
  contents: read

jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@11d5960a326750d5838078e36cf38b85af677262 # v4.4.0
        with:
          persist-credentials: false
      - uses: dart-lang/setup-dart@2286a0c042b44434fe26d292bbce8d34f7ec662b # v1.8.2
      - run: dart pub get
      - run: dart analyze
      - run: dart format --output=none --set-exit-if-changed .
      - run: dart pub global activate cadence_cli 0.10.0
      - run: cadence check
        working-directory: __name___service
      - run: dart test
        working-directory: __name___service
''',
  'README.md': r'''
# __name__

A cadence service, made with `cadence create`.

- `__name___contracts`: the public contracts. A client can use this package.
- `__name___service`: the handlers, the stores and the app.

## Run it

```sh
dart pub get
cd __name___service
dart run bin/server.dart       # serves on http://localhost:8080
curl http://localhost:8080/notes/nte_1
```

## Check it

```sh
cadence check                  # in __name___service: all startup issues, the lints and the snapshots
dart test                      # in __name___service
```

The files are yours. `cadence create` wrote them one time, and no command writes them again.
''',
  '__name___contracts/lib/__name___contracts.dart': r'''
/// The public contracts of the __name__ service.
library;

export 'notes/get_note.dart';
export 'notes/note_rules.dart';
export 'notes/outgoing_note.dart';
''',
  '__name___contracts/lib/notes/get_note.dart': r'''
/// The incoming contract and the endpoint of `GetNote`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'note_rules.dart';
import 'outgoing_note.dart';

/// A request for one note: the public id of the note.
// The starter writes this contract by hand, so that you see what the generator writes. For a new contract, use the
// generator.
// ignore: cadence_lints/prefer_generated_contracts
const incomingGetNote = RequestContract<String>(name: 'IncomingGetNote', read: _read);

Checked<String> _read(RequestReader r) {
  // A read gives a `Field`. If a read fails, the reader keeps the issue and continues.
  // Thus the response gives all the issues together.
  // `build` calls its function only if each read passed. Read `.value` only in that function.
  final noteId = r.path('noteId', NoteRules.id);
  return r.build(() => noteId.value);
}

/// `GET /notes/:noteId`: gets one note.
///
/// The handler gives `404` if there is no note with the id.
const getNote = Endpoint<String>.get(
  '/notes/:noteId',
  name: 'GetNote',
  incoming: incomingGetNote,
  authentication: Authentication.none,
  description: 'Fetch one note.',
  responses: {200: ResponseSpec.of(OutgoingNote.contract)},
  issues: {NotFound.info},
);
''',
  '__name___contracts/lib/notes/note_rules.dart': r'''
/// The rules of the fields of a note.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The rules of the fields of a note.
abstract final class NoteRules {
  /// The public id of a note, for example `nte_1`.
  static const id = TextRule(
    maxLength: 36,
    pattern: r'^nte_[a-z0-9]{1,32}$',
    patternName: 'note id',
    examples: ['nte_1'],
  );

  /// The title of a note: 1 to 200 characters.
  static const title = TextRule(minLength: 1, maxLength: 200, examples: ['Shopping']);

  /// The text of a note: 10 000 characters or fewer.
  static const text = TextRule(maxLength: 10000, examples: ['Milk, bread and tea.']);
}
''',
  '__name___contracts/lib/notes/outgoing_note.dart': r'''
/// The outgoing contract of a note.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'note_rules.dart';

/// A note in a response.
final class OutgoingNote {
  /// Makes the note.
  const OutgoingNote({required this.id, required this.title, required this.text});

  /// The public id of the note.
  final String id;

  /// The title of the note.
  final String title;

  /// The text of the note.
  final String text;

  /// The contract of a note.
  // The starter writes this contract by hand, so that you see what the generator writes. For a new contract, use the
  // generator.
  // ignore: cadence_lints/prefer_generated_contracts
  static const contract = Contract<OutgoingNote>(name: 'OutgoingNote', schema: ObjectRule(_read), toData: _toData);

  static Checked<OutgoingNote> _read(ObjectReader f) {
    final id = f.required('id', const Described(NoteRules.id, 'The public id of the note.'));
    final title = f.required('title', const Described(NoteRules.title, 'The title of the note.'));
    final text = f.required('text', const Described(NoteRules.text, 'The text of the note.'));
    return f.build(() => OutgoingNote(id: id.value, title: title.value, text: text.value));
  }

  static Object? _toData(OutgoingNote note) => {'id': note.id, 'title': note.title, 'text': note.text};

  @override
  bool operator ==(Object other) =>
      other is OutgoingNote && other.id == id && other.title == title && other.text == text;

  @override
  int get hashCode => Object.hash(id, title, text);

  @override
  String toString() => 'OutgoingNote($id, $title)';
}
''',
  '__name___contracts/pubspec.yaml': r'''
name: __name___contracts
description: The public contracts of the __name__ service.
publish_to: none

environment:
  sdk: ^3.11.0

resolution: workspace

dependencies:
  cadence_contract: ^0.12.0
''',
  '__name___service/bin/server.dart': r'''
/// Serves the __name__ service on a local machine.
///
/// Run `dart run bin/server.dart`. The server listens on `localhost:8080`. Set the environment variable `PORT` to
/// use a different port. Set `DATABASE_PATH` to keep the notes in a SQLite file. Press Ctrl+C to stop the server.
///
/// SQLite is for one process. Do not run two servers on the same file.
library;

import 'dart:io';

import 'package:__name___service/__name___service.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';

Future<void> main() => serveShelf(
  () async => switch (await devRoot()) {
    Fail(:final issues) => Fail(issues),
    Pass(:final value) => build__Name__App(value),
  },
  port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
);
''',
  '__name___service/cadence.yaml': r'''
# The configuration of the __name__ service for the `cadence` command.
app: package:__name___service/build___name___app.dart#build__Name__App
roots:
  tooling: package:__name___service/roots.dart#toolingRoot
  dev: package:__name___service/roots.dart#devRoot
''',
  '__name___service/dev_data/R__welcome_note.sql': r'''
-- The data of the dev database only. A production database does not get it.
-- Flyway applies a file that starts with R__ again each time that the file changes.
INSERT OR IGNORE INTO notes (note_id, title, body)
VALUES ('nte_1', 'Welcome', 'This note comes from dev_data.');
''',
  '__name___service/lib/__name___deps.dart': r'''
/// The dependencies of the handlers of the __name__ service.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_sqlite/cadence_sqlite.dart';

import 'notes/note_store.dart';
import 'notes/sqlite_note_store.dart';

/// The dependencies that the route factories get. They are also the root of the app.
///
/// A root with a [database] uses SQLite. The unit of work of the app begins a transaction for each request, and
/// [__Name__Deps.bound] gives the stores of that transaction. A root with no [database] has its stores in memory,
/// and each request uses the root.
final class __Name__Deps {
  /// Makes the dependencies.
  const __Name__Deps({required this.notes, this.database});

  /// Makes the dependencies of a test. Each store that you do not give is an empty store in memory.
  factory __Name__Deps.fake({NoteStore? notes}) => __Name__Deps(notes: notes ?? InMemoryNoteStore());

  /// Makes the root on the SQLite [database]. A request with no transaction uses its stores.
  factory __Name__Deps.sqlite(SqliteDatabase database) =>
      __Name__Deps(notes: SqliteNoteStore.unbound(database), database: database);

  /// Makes the dependencies of a request in the transaction [tx] of the [root].
  factory __Name__Deps.bound(__Name__Deps root, SqliteTx tx, Work<__Name__Deps> work) =>
      __Name__Deps(notes: SqliteNoteStore(tx, work: work), database: root.database);

  /// The store of the notes.
  final NoteStore notes;

  /// The SQLite database, or `null` if the stores are in memory.
  final SqliteDatabase? database;
}
''',
  '__name___service/lib/__name___service.dart': r'''
/// The handlers, the stores and the app of the __name__ service.
library;

export '__name___deps.dart';
export 'build___name___app.dart';
export 'notes/get_note_handler.dart';
export 'notes/note.dart';
export 'notes/note_store.dart';
export 'notes/sqlite_note_store.dart';
export 'roots.dart';
export 'routes.dart';
''',
  '__name___service/lib/build___name___app.dart': r'''
/// The app of the __name__ service.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sqlite/cadence_sqlite.dart';

import '__name___deps.dart';
import 'routes.dart';

/// The namespace of the service. It takes the place of `cadence` in the issue codes of the framework, the
/// OpenAPI extensions and the paths of `cadence dev`, for example `__name__.not_found`.
///
/// This is the only place that gives the namespace. Each build of the app records it for the `cadence` command.
const serviceNamespace = '__name__';

/// Builds the app of the service from the [root]. Each runtime and the `cadence` command use this function.
///
/// The function does no I/O. If the configuration has an error, the result is a `Fail` with all issues.
///
/// - [auth]: the authenticator. The routes of the template need none.
/// - [security]: the security policy. The default is strict.
/// - [logs]: the log policy. `cadence dev` gives a text log.
Checked<SimpleApp<__Name__Deps>> build__Name__App(
  __Name__Deps root, {
  Authenticator<__Name__Deps>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
  LogPolicy? logs,
}) => App.build(
  routes: [
    ...serviceRoutes,
    // The OpenAPI document is at `/openapi.json`, and a page that shows it in a browser is at `/openapi`.
    // To serve only the document, give `ui: .none`.
    ...openApiRoutes(serviceRoutes, title: '__name___service', namespace: serviceNamespace),
  ],
  root: root,
  work: const __Name__UnitOfWork(),
  authenticator: auth,
  security: security,
  observability: logs == null ? const Observability.stdout() : Observability(logs: logs),
  namespace: serviceNamespace,
);

/// The unit of work of the service: one SQLite transaction for each request.
///
/// A request that can write waits for the write connection, and the writes go one after the other. A `GET` reads
/// and does not wait. If the root has no database, the stores are in memory, and the work of each request uses the
/// root.
final class __Name__UnitOfWork implements UnitOfWork<__Name__Deps, __Name__Deps> {
  /// Makes the unit of work.
  const __Name__UnitOfWork();

  static final _memory = TransactionUnitOfWork<__Name__Deps, __Name__Deps, __Name__Deps>(
    begin: (root, options) async => Pass(root),
    bind: (root, transaction, work) => root,
    commit: (transaction) async => const Pass(null),
    rollback: (transaction) async => const Pass(null),
    unbound: (root) => root,
  );

  static final _sqlite = SqliteUnitOfWork<__Name__Deps, __Name__Deps>(
    database: (root) => root.database!,
    bind: __Name__Deps.bound,
    unbound: (root) => root,
  );

  @override
  Future<Checked<Work<__Name__Deps>>> begin(
    __Name__Deps root, {
    required String requestId,
    WorkOptions options = const WorkOptions(),
  }) => (root.database == null ? _memory : _sqlite).begin(root, requestId: requestId, options: options);

  @override
  RetryPolicy get retry => const RetryPolicy();

  @override
  __Name__Deps Function(__Name__Deps root) get unbound => (root) => root;
}
''',
  '__name___service/lib/notes/get_note_handler.dart': r'''
/// The handler of `GetNote`.
library;

import 'package:__name___contracts/__name___contracts.dart';
import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '../__name___deps.dart';
import 'note_store.dart';

/// Gives one note.
///
/// If the store fails, the reply has the issues of the store. If there is no note with the id, the reply is `404`.
/// The handler does not throw.
///
/// This handler is a class, to show each part of a handler: the route, the function that gets the dependencies, and
/// `handle`. A short handler with no gates can also be a function with `Route.handle`. See the page Handlers.
final class GetNoteHandler extends ActionHandler<String> {
  /// Makes the handler with the store of the notes.
  GetNoteHandler(this._notes);

  final NoteStore _notes;

  /// The route of `GetNote`.
  static const route = Route<String, __Name__Deps>.of(getNote, _create);

  static GetNoteHandler _create(__Name__Deps deps) => GetNoteHandler(deps.notes);

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (await _notes.findById(incoming)) {
    Fail(:final issues) => Reply.reject(issues),
    Pass(value: null) => Reply.fail(NotFound('note', incoming)),
    Pass(value: final note?) => Reply.ok(
      OutgoingNote.contract.of(OutgoingNote(id: note.id, title: note.title, text: note.text)),
    ),
  };
}
''',
  '__name___service/lib/notes/note.dart': r'''
/// The model of a note.
library;

/// A note of the service.
final class Note {
  /// Makes the note.
  const Note({required this.id, required this.title, required this.text});

  /// The public id, for example `nte_1`.
  final String id;

  /// The title.
  final String title;

  /// The text.
  final String text;
}
''',
  '__name___service/lib/notes/note_store.dart': r'''
/// The store of the notes.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'note.dart';

/// Keeps the notes.
abstract interface class NoteStore {
  /// Gives the note with the [id], or `null` if there is no note with the id.
  ///
  /// If the store fails, the result is a `Fail`. This method does not throw.
  Future<Checked<Note?>> findById(String id);
}

/// A [NoteStore] in memory.
final class InMemoryNoteStore implements NoteStore {
  /// Makes the store with the [notes].
  InMemoryNoteStore([Iterable<Note> notes = const []]) : _notes = {for (final note in notes) note.id: note};

  final Map<String, Note> _notes;

  @override
  Future<Checked<Note?>> findById(String id) async => Pass(_notes[id]);
}
''',
  '__name___service/lib/notes/sqlite_note_store.dart': r'''
/// The store of the notes on SQLite.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sqlite/cadence_sqlite.dart';

import 'note.dart';
import 'note_store.dart';

/// A [NoteStore] in the table `notes` of a SQLite database.
///
/// The file `migrations/V1__notes.sql` makes the table. Apply it before the first request.
final class SqliteNoteStore implements NoteStore {
  /// Makes a store in the transaction [tx] of a request.
  ///
  /// If you give [work], the store calls `work.check()` before each call.
  const SqliteNoteStore(SqliteTx this.tx, {Work<Object?>? work}) : _database = null, _work = work;

  /// Makes a store with no transaction. Each call reads on a read connection of the [database].
  const SqliteNoteStore.unbound(SqliteDatabase database) : tx = null, _database = database, _work = null;

  /// The transaction of the request, or `null` for a store with no transaction.
  final SqliteTx? tx;

  final SqliteDatabase? _database;
  final Work<Object?>? _work;

  static const _findById = 'SELECT note_id, title, body FROM notes WHERE note_id = ?';

  @override
  Future<Checked<Note?>> findById(String id) async {
    if (_work?.check() case Fail(:final issues)) return Fail(issues);
    final found = switch ((tx, _database)) {
      (final tx?, _) => await tx.execute(_findById, [id]),
      (_, final database?) => await database.read(_findById, [id]),
      _ => Fail<SqliteResult>(Issues.single(Unexpected(StateError('SqliteNoteStore has no database.')))),
    };
    return found.map(
      (result) => switch (result.rows.firstOrNull) {
        {'note_id': final String noteId, 'title': final String title, 'body': final String body} => Note(
          id: noteId,
          title: title,
          text: body,
        ),
        _ => null,
      },
    );
  }
}
''',
  '__name___service/lib/roots.dart': r'''
/// The roots that `cadence.yaml` names for the `cadence` command.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_sqlite/cadence_sqlite.dart';

import '__name___deps.dart';
import 'notes/note.dart';
import 'notes/note_store.dart';

/// Makes the root of the tooling commands, for example `cadence check`. It does no I/O.
__Name__Deps toolingRoot() => __Name__Deps.fake();

/// The note that [devRoot] adds.
const _welcome = Note(id: 'nte_1', title: 'Welcome', text: 'This note comes from devRoot.');

/// Makes the root of `cadence dev` and of `bin/server.dart`, with one note, `nte_1`.
///
/// If the environment variable `DATABASE_PATH` has a value, the root uses that SQLite file. The root does not
/// change the tables. Apply the files of `migrations` and `dev_data` with Flyway, or with an other migration tool,
/// before the start. If `DATABASE_PATH` has no value, the store is in memory.
///
/// If the file cannot be opened, the result is a `Fail`. This function does not throw.
Future<Checked<__Name__Deps>> devRoot() async {
  final path = Platform.environment['DATABASE_PATH'];
  if (path == null || path.isEmpty) return Pass(__Name__Deps(notes: InMemoryNoteStore(const [_welcome])));
  return (await SqliteDatabase.open(path)).map(__Name__Deps.sqlite);
}
''',
  '__name___service/lib/routes.dart': r'''
/// The routes of the __name__ service.
library;

import 'package:cadence/cadence.dart';

import '__name___deps.dart';
import 'notes/get_note_handler.dart';

/// All routes of the service. Add the route of each new handler here.
const serviceRoutes = <Route<Object?, __Name__Deps>>[GetNoteHandler.route];
''',
  '__name___service/migrations/V1__notes.sql': r'''
-- The table of the notes. Flyway applies each file of this folder once, in the sequence of its version.
-- To change the table, add a new file with the next version, for example V2__note_tags.sql. Do not change this file.
CREATE TABLE notes (
  note_id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  body TEXT NOT NULL
);
''',
  '__name___service/pubspec.yaml': r'''
name: __name___service
description: The handlers, the stores and the app of the __name__ service.
publish_to: none

environment:
  sdk: ^3.11.0

resolution: workspace

dependencies:
  cadence: ^0.12.0
  cadence_contract: ^0.12.0
  cadence_shelf: ^0.12.0
  cadence_sqlite: ^0.3.0
  __name___contracts: any

dev_dependencies:
  cadence_test: ^0.12.0
  test: ^1.31.1
''',
  '__name___service/test/contracts/v1.snapshot.json': r'''
{
  "GetNote": {
    "method": "GET",
    "path": "/notes/:noteId",
    "incoming": {
      "name": "IncomingGetNote",
      "type": "request",
      "constraints": {
        "body": "none"
      },
      "children": {
        "path": {
          "type": "object",
          "constraints": {
            "required": [
              "noteId"
            ]
          },
          "children": {
            "noteId": {
              "type": "string",
              "constraints": {
                "maxLength": 36,
                "pattern": "^nte_[a-z0-9]{1,32}$",
                "patternName": "note id"
              },
              "examples": [
                "nte_1"
              ]
            }
          }
        }
      }
    },
    "responses": {
      "200": {
        "body": {
          "name": "OutgoingNote",
          "type": "object",
          "constraints": {
            "required": [
              "id",
              "title",
              "text"
            ]
          },
          "children": {
            "id": {
              "type": "string",
              "constraints": {
                "maxLength": 36,
                "pattern": "^nte_[a-z0-9]{1,32}$",
                "patternName": "note id"
              },
              "description": "The public id of the note.",
              "examples": [
                "nte_1"
              ]
            },
            "title": {
              "type": "string",
              "constraints": {
                "minLength": 1,
                "maxLength": 200
              },
              "description": "The title of the note.",
              "examples": [
                "Shopping"
              ]
            },
            "text": {
              "type": "string",
              "constraints": {
                "maxLength": 10000
              },
              "description": "The text of the note.",
              "examples": [
                "Milk, bread and tea."
              ]
            }
          }
        }
      }
    }
  }
}
''',
  '__name___service/test/contracts_test.dart': r'''
import 'package:__name___service/__name___service.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  test('the contracts of the service agree with the snapshot in test/contracts', () {
    // The check reads the routes, the versions and the namespace from the app, the same as `cadence check`.
    expectAppSnapshots(expectPass(build__Name__App(toolingRoot())));
  });
}
''',
  '__name___service/test/get_note_test.dart': r'''
import 'package:__name___contracts/__name___contracts.dart';
import 'package:__name___service/__name___service.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/__name___app.dart';

void main() {
  final app = __nameCamel__App(
    dependencies: __Name__Deps.fake(notes: InMemoryNoteStore(const [Note(id: 'nte_1', title: 'Milk', text: 'Buy milk.')])),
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
    expect(await app.send(MkRequest.get('/notes/lamp')), hasIssue(code: '__name__.invalid_format', pointer: '/path/noteId'));
  });
}
''',
  '__name___service/test/sqlite_note_store_test.dart': r'''
import 'dart:io';

import 'package:__name___service/__name___service.dart';
import 'package:cadence/cadence.dart';
import 'package:cadence_sqlite/cadence_sqlite.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late SqliteDatabase database;

  // Make a new SQLite file with the files of `migrations` and `dev_data`, the same as Flyway.
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('__name___test_');
    database = (await SqliteDatabase.open('${dir.path}/notes.db')).valueOrNull!;
    for (final folder in ['migrations', 'dev_data']) {
      final files = Directory(folder).listSync().whereType<File>().toList()..sort((a, b) => a.path.compareTo(b.path));
      for (final file in files) {
        await database.writer.script(file.readAsStringSync());
      }
    }
  });

  tearDown(() async {
    await database.close();
    await dir.delete(recursive: true);
  });

  test('SqliteNoteStore finds the note of dev_data, and gives null for an other id', () async {
    final store = SqliteNoteStore.unbound(database);
    final found = (await store.findById('nte_1')).valueOrNull;
    expect((found?.title, found?.text), ('Welcome', 'This note comes from dev_data.'));
    expect((await store.findById('nte_missing')).valueOrNull, isNull);
  });

  test('a request reads the note in the transaction of its work', () async {
    final tx = (await SqliteTx.begin(
      database,
      const WorkOptions(readOnly: false),
      queueTimeout: const Duration(seconds: 1),
    )).valueOrNull!;
    final found = (await SqliteNoteStore(tx).findById('nte_1')).valueOrNull;
    expect(found?.id, 'nte_1');
    await tx.rollback();
  });
}
''',
  '__name___service/test/support/__name___app.dart': r'''
/// The test fixture of the __name__ service.
library;

import 'package:__name___service/__name___service.dart';
import 'package:cadence_test/cadence_test.dart';

/// Makes an `MkApp` of the app that the service runs, from `build__Name__App`.
///
/// The test app has each setting of the builder: the routes, the authenticator, the security and the namespace.
/// Thus a setting that you add to `build__Name__App` is also in the tests. `MkApp.of` adds the parts of a test: the
/// logs, the clock, strict mode, and a fake store for each store that the routes need.
///
/// Each test starts with one call, for example `__nameCamel__App(dependencies: __Name__Deps.fake(notes: store))`.
///
/// - [dependencies]: the default is `__Name__Deps.fake()`, with an empty store in memory for each store.
MkApp<__Name__Deps> __nameCamel__App({__Name__Deps? dependencies}) =>
    MkApp.of(expectPass(build__Name__App(dependencies ?? __Name__Deps.fake())));
''',
  'analysis_options.yaml': r'''
# The analysis options of the __name__ service.
analyzer:
  language:
    strict-casts: true
    strict-inference: true
    strict-raw-types: true

formatter:
  page_width: 120

# The rules of cadence, for example no `throw` in a handler. The IDE shows them while you type.
# Restart the analysis server after you change the plugins.
plugins:
  cadence_lints:
    version: ^0.3.0
''',
  'compose.yaml': r'''
# Makes the SQLite file of the dev loop with Flyway, if you have Docker or Podman. The service does not need this
# file: it runs in memory with no database, and it can use any SQLite file with the files of `migrations` applied.
# In this folder, run `docker compose run --rm flyway`, or `podman compose run --rm flyway`.
# Flyway applies the files of `__name___service/migrations`, then of `__name___service/dev_data`, to
# `__name___service/data/dev.db`. Then give the file to the service:
#   DATABASE_PATH=data/dev.db
services:
  flyway:
    image: flyway/flyway:11
    command: migrate
    environment:
      FLYWAY_URL: jdbc:sqlite:/flyway/data/dev.db
      FLYWAY_LOCATIONS: filesystem:/flyway/migrations,filesystem:/flyway/dev_data
    volumes:
      - ./__name___service/migrations:/flyway/migrations:ro
      - ./__name___service/dev_data:/flyway/dev_data:ro
      - ./__name___service/data:/flyway/data
''',
  'gitignore': r'''
.dart_tool/
build/
# The SQLite files of the dev loop.
*.db
*.db-shm
*.db-wal
''',
  'pubspec.yaml': r'''
name: __name___workspace
description: The workspace of the __name__ service.
publish_to: none

environment:
  sdk: ^3.11.0

workspace:
  - __name___contracts
  - __name___service
''',
});

/// The template of a service on dart_frog, for `cadence create --runtime dart_frog`.
const dartFrogTemplate = ProjectTemplate('dart_frog', {
  '.github/workflows/ci.yaml': r'''
# Runs the checks of the __name__ service on each push and pull request.
#
# Each action is pinned by a full commit SHA, because a tag can move to other code. The comment gives the version.
name: ci

on:
  push:
  pull_request:

# The job only reads the repository.
permissions:
  contents: read

jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@11d5960a326750d5838078e36cf38b85af677262 # v4.4.0
        with:
          persist-credentials: false
      - uses: dart-lang/setup-dart@2286a0c042b44434fe26d292bbce8d34f7ec662b # v1.8.2
      - run: dart pub get
      - run: dart analyze
      - run: dart format --output=none --set-exit-if-changed .
      - run: dart pub global activate cadence_cli 0.10.0
      - run: cadence check
        working-directory: __name___service
      - run: dart test
        working-directory: __name___service
''',
  'README.md': r'''
# __name__

A cadence service on dart_frog, made with `cadence create --runtime dart_frog`.

- `__name___contracts`: the public contracts. A client can use this package.
- `__name___service`: the handlers, the stores and the app, with the routes of dart_frog in `routes/`.

dart_frog finds the route files. `routes/notes/[noteId].dart` gives each method to its cadence route with
`cadenceFrog`, and `routes/[...path].dart` gives each other request to the app with `cadenceApp`.
`routes/_middleware.dart` and `main.dart` use the `host` of `lib/host.dart`, so the app builds before the server
opens.

## Run it

```sh
dart pub get
dart pub global activate dart_frog_cli
cd __name___service
dart_frog dev                  # serves on http://localhost:8080
curl http://localhost:8080/notes/nte_1
```

## Check it

```sh
cadence check                  # in __name___service: all startup issues, the lints and the snapshots
dart test                      # in __name___service
cadence dev                    # in __name___service: the app on shelf, with the trace explorer at /_cadence
```

The files are yours. `cadence create` wrote them one time, and no command writes them again.
''',
  '__name___contracts/lib/__name___contracts.dart': r'''
/// The public contracts of the __name__ service.
library;

export 'notes/get_note.dart';
export 'notes/note_rules.dart';
export 'notes/outgoing_note.dart';
''',
  '__name___contracts/lib/notes/get_note.dart': r'''
/// The incoming contract and the endpoint of `GetNote`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'note_rules.dart';
import 'outgoing_note.dart';

/// A request for one note: the public id of the note.
// The starter writes this contract by hand, so that you see what the generator writes. For a new contract, use the
// generator.
// ignore: cadence_lints/prefer_generated_contracts
const incomingGetNote = RequestContract<String>(name: 'IncomingGetNote', read: _read);

Checked<String> _read(RequestReader r) {
  // A read gives a `Field`. If a read fails, the reader keeps the issue and continues.
  // Thus the response gives all the issues together.
  // `build` calls its function only if each read passed. Read `.value` only in that function.
  final noteId = r.path('noteId', NoteRules.id);
  return r.build(() => noteId.value);
}

/// `GET /notes/:noteId`: gets one note.
///
/// The handler gives `404` if there is no note with the id.
const getNote = Endpoint<String>.get(
  '/notes/:noteId',
  name: 'GetNote',
  incoming: incomingGetNote,
  authentication: Authentication.none,
  description: 'Fetch one note.',
  responses: {200: ResponseSpec.of(OutgoingNote.contract)},
  issues: {NotFound.info},
);
''',
  '__name___contracts/lib/notes/note_rules.dart': r'''
/// The rules of the fields of a note.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The rules of the fields of a note.
abstract final class NoteRules {
  /// The public id of a note, for example `nte_1`.
  static const id = TextRule(
    maxLength: 36,
    pattern: r'^nte_[a-z0-9]{1,32}$',
    patternName: 'note id',
    examples: ['nte_1'],
  );

  /// The title of a note: 1 to 200 characters.
  static const title = TextRule(minLength: 1, maxLength: 200, examples: ['Shopping']);

  /// The text of a note: 10 000 characters or fewer.
  static const text = TextRule(maxLength: 10000, examples: ['Milk, bread and tea.']);
}
''',
  '__name___contracts/lib/notes/outgoing_note.dart': r'''
/// The outgoing contract of a note.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'note_rules.dart';

/// A note in a response.
final class OutgoingNote {
  /// Makes the note.
  const OutgoingNote({required this.id, required this.title, required this.text});

  /// The public id of the note.
  final String id;

  /// The title of the note.
  final String title;

  /// The text of the note.
  final String text;

  /// The contract of a note.
  // The starter writes this contract by hand, so that you see what the generator writes. For a new contract, use the
  // generator.
  // ignore: cadence_lints/prefer_generated_contracts
  static const contract = Contract<OutgoingNote>(name: 'OutgoingNote', schema: ObjectRule(_read), toData: _toData);

  static Checked<OutgoingNote> _read(ObjectReader f) {
    final id = f.required('id', const Described(NoteRules.id, 'The public id of the note.'));
    final title = f.required('title', const Described(NoteRules.title, 'The title of the note.'));
    final text = f.required('text', const Described(NoteRules.text, 'The text of the note.'));
    return f.build(() => OutgoingNote(id: id.value, title: title.value, text: text.value));
  }

  static Object? _toData(OutgoingNote note) => {'id': note.id, 'title': note.title, 'text': note.text};

  @override
  bool operator ==(Object other) =>
      other is OutgoingNote && other.id == id && other.title == title && other.text == text;

  @override
  int get hashCode => Object.hash(id, title, text);

  @override
  String toString() => 'OutgoingNote($id, $title)';
}
''',
  '__name___contracts/pubspec.yaml': r'''
name: __name___contracts
description: The public contracts of the __name__ service.
publish_to: none

environment:
  sdk: ^3.11.0

resolution: workspace

dependencies:
  cadence_contract: ^0.12.0
''',
  '__name___service/cadence.yaml': r'''
# The configuration of the __name__ service for the `cadence` command.
app: package:__name___service/build___name___app.dart#build__Name__App
roots:
  tooling: package:__name___service/roots.dart#toolingRoot
  dev: package:__name___service/roots.dart#devRoot
''',
  '__name___service/lib/__name___deps.dart': r'''
/// The dependencies of the handlers of the __name__ service.
library;

import 'notes/note_store.dart';

/// The dependencies that the route factories get.
///
/// The service has no unit of work yet. Thus the root of the app is also the dependencies of each request. When
/// you add a database, give `App.build` a unit of work that binds the dependencies to each transaction.
final class __Name__Deps {
  /// Makes the dependencies.
  const __Name__Deps({required this.notes});

  /// Makes the dependencies of a test. Each store that you do not give is an empty store in memory.
  factory __Name__Deps.fake({NoteStore? notes}) => __Name__Deps(notes: notes ?? InMemoryNoteStore());

  /// The store of the notes.
  final NoteStore notes;
}
''',
  '__name___service/lib/__name___service.dart': r'''
/// The handlers, the stores and the app of the __name__ service.
library;

export '__name___deps.dart';
export 'build___name___app.dart';
export 'host.dart';
export 'notes/get_note_handler.dart';
export 'notes/note.dart';
export 'notes/note_store.dart';
export 'roots.dart';
export 'routes.dart';
''',
  '__name___service/lib/build___name___app.dart': r'''
/// The app of the __name__ service.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '__name___deps.dart';
import 'routes.dart';

/// The namespace of the service. It takes the place of `cadence` in the issue codes of the framework, the
/// OpenAPI extensions and the paths of `cadence dev`, for example `__name__.not_found`.
///
/// Change the namespace only here. `build__Name__App` gives it to `App.build` and to `openApiRoutes`. The tests,
/// the logs, the traces and the `cadence` command read it from the app.
const serviceNamespace = '__name__';

/// Builds the app of the service from the [root]. Each runtime and the `cadence` command use this function.
///
/// The function does no I/O. If the configuration has an error, the result is a `Fail` with all issues.
///
/// - [auth]: the authenticator. The routes of the template need none.
/// - [security]: the security policy. The default is strict.
/// - [logs]: the log policy. `cadence dev` gives a text log.
Checked<SimpleApp<__Name__Deps>> build__Name__App(
  __Name__Deps root, {
  Authenticator<__Name__Deps>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
  LogPolicy? logs,
}) => App.build(
  routes: [
    ...serviceRoutes,
    // The OpenAPI document is at `/openapi.json`, and a page that shows it in a browser is at `/openapi`.
    // To serve only the document, give `ui: .none`.
    ...openApiRoutes(serviceRoutes, title: '__name___service', namespace: serviceNamespace),
  ],
  root: root,
  work: const UnitOfWork.none(reason: 'the stores of the template are in memory'),
  authenticator: auth,
  security: security,
  observability: logs == null ? const Observability.stdout() : Observability(logs: logs),
  namespace: serviceNamespace,
);
''',
  '__name___service/lib/host.dart': r'''
/// The host of the __name__ app on dart_frog.
library;

import 'package:cadence_dart_frog/cadence_dart_frog.dart';

import '__name___deps.dart';
import 'build___name___app.dart';
import 'roots.dart';

/// The app of the service on dart_frog, with the root of `devRoot`.
///
/// `routes/_middleware.dart` gives the app to each request with `host.provider`. `main.dart` builds the app before
/// the server opens with `host.run`. Give `jobs: true` when the app has jobs.
final host = CadenceHost<__Name__Deps, __Name__Deps>(() => build__Name__App(devRoot()));
''',
  '__name___service/lib/notes/get_note_handler.dart': r'''
/// The handler of `GetNote`.
library;

import 'package:__name___contracts/__name___contracts.dart';
import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '../__name___deps.dart';
import 'note_store.dart';

/// Gives one note.
///
/// If the store fails, the reply has the issues of the store. If there is no note with the id, the reply is `404`.
/// The handler does not throw.
///
/// This handler is a class, to show each part of a handler: the route, the function that gets the dependencies, and
/// `handle`. A short handler with no gates can also be a function with `Route.handle`. See the page Handlers.
final class GetNoteHandler extends ActionHandler<String> {
  /// Makes the handler with the store of the notes.
  GetNoteHandler(this._notes);

  final NoteStore _notes;

  /// The route of `GetNote`.
  static const route = Route<String, __Name__Deps>.of(getNote, _create);

  static GetNoteHandler _create(__Name__Deps deps) => GetNoteHandler(deps.notes);

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (await _notes.findById(incoming)) {
    Fail(:final issues) => Reply.reject(issues),
    Pass(value: null) => Reply.fail(NotFound('note', incoming)),
    Pass(value: final note?) => Reply.ok(
      OutgoingNote.contract.of(OutgoingNote(id: note.id, title: note.title, text: note.text)),
    ),
  };
}
''',
  '__name___service/lib/notes/note.dart': r'''
/// The model of a note.
library;

/// A note of the service.
final class Note {
  /// Makes the note.
  const Note({required this.id, required this.title, required this.text});

  /// The public id, for example `nte_1`.
  final String id;

  /// The title.
  final String title;

  /// The text.
  final String text;
}
''',
  '__name___service/lib/notes/note_store.dart': r'''
/// The store of the notes.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'note.dart';

/// Keeps the notes.
abstract interface class NoteStore {
  /// Gives the note with the [id], or `null` if there is no note with the id.
  ///
  /// If the store fails, the result is a `Fail`. This method does not throw.
  Future<Checked<Note?>> findById(String id);
}

/// A [NoteStore] in memory.
final class InMemoryNoteStore implements NoteStore {
  /// Makes the store with the [notes].
  InMemoryNoteStore([Iterable<Note> notes = const []]) : _notes = {for (final note in notes) note.id: note};

  final Map<String, Note> _notes;

  @override
  Future<Checked<Note?>> findById(String id) async => Pass(_notes[id]);
}
''',
  '__name___service/lib/roots.dart': r'''
/// The roots that `cadence.yaml` names for the `cadence` command.
library;

import '__name___deps.dart';
import 'notes/note.dart';
import 'notes/note_store.dart';

/// Makes the root of the tooling commands, for example `cadence check`. It does no I/O.
__Name__Deps toolingRoot() => __Name__Deps.fake();

/// Makes the root of `cadence dev` and of `bin/server.dart`: a store in memory with one note, `nte_1`.
__Name__Deps devRoot() => __Name__Deps(
  notes: InMemoryNoteStore(const [Note(id: 'nte_1', title: 'Welcome', text: 'This note comes from devRoot.')]),
);
''',
  '__name___service/lib/routes.dart': r'''
/// The routes of the __name__ service.
library;

import 'package:cadence/cadence.dart';

import '__name___deps.dart';
import 'notes/get_note_handler.dart';

/// All routes of the service. Add the route of each new handler here.
const serviceRoutes = <Route<Object?, __Name__Deps>>[GetNoteHandler.route];
''',
  '__name___service/main.dart': r'''
// The entry point of dart_frog. It builds the app, and starts the workers, before the server opens.

import 'dart:io';

import 'package:__name___service/__name___service.dart';
import 'package:dart_frog/dart_frog.dart';

Future<HttpServer> run(Handler handler, InternetAddress ip, int port) => host.run(handler, ip, port);
''',
  '__name___service/pubspec.yaml': r'''
name: __name___service
description: The handlers, the stores and the app of the __name__ service.
publish_to: none

environment:
  sdk: ^3.11.0

resolution: workspace

dependencies:
  cadence: ^0.12.0
  cadence_contract: ^0.12.0
  cadence_dart_frog: ^0.6.0
  __name___contracts: any
  dart_frog: ^1.2.8

dev_dependencies:
  # cadence dev serves the app on shelf, with the trace explorer.
  cadence_shelf: ^0.12.0
  cadence_test: ^0.12.0
  test: ^1.31.1
''',
  '__name___service/routes/[...path].dart': r'''
// Gives each other request to the cadence app, for example /openapi.json. A path with no route gets the 404 of
// cadence. dart_frog gives the path as the second argument. The app reads the path from the request.

import 'package:cadence_dart_frog/cadence_dart_frog.dart';
import 'package:dart_frog/dart_frog.dart';

Future<Response> onRequest(RequestContext context, String _) => cadenceApp(context);
''',
  '__name___service/routes/_middleware.dart': r'''
// Gives the cadence app to each request. If the app does not build, each request gets 503.

import 'package:__name___service/__name___service.dart';
import 'package:dart_frog/dart_frog.dart';

Handler middleware(Handler handler) => handler.use(host.provider);
''',
  '__name___service/routes/notes/[noteId].dart': r'''
// The route of /notes/:noteId. dart_frog finds the file, and cadence serves the routes of each method. A method
// that is not in the map gets 405 with Allow.

import 'package:__name___service/__name___service.dart';
import 'package:cadence_dart_frog/cadence_dart_frog.dart';
import 'package:dart_frog/dart_frog.dart';

Future<Response> onRequest(RequestContext context, String noteId) => cadenceFrog(
  context,
  routes: {
    HttpMethod.get: [GetNoteHandler.route],
  },
  pathParameters: {'noteId': noteId},
);
''',
  '__name___service/test/contracts/v1.snapshot.json': r'''
{
  "GetNote": {
    "method": "GET",
    "path": "/notes/:noteId",
    "incoming": {
      "name": "IncomingGetNote",
      "type": "request",
      "constraints": {
        "body": "none"
      },
      "children": {
        "path": {
          "type": "object",
          "constraints": {
            "required": [
              "noteId"
            ]
          },
          "children": {
            "noteId": {
              "type": "string",
              "constraints": {
                "maxLength": 36,
                "pattern": "^nte_[a-z0-9]{1,32}$",
                "patternName": "note id"
              },
              "examples": [
                "nte_1"
              ]
            }
          }
        }
      }
    },
    "responses": {
      "200": {
        "body": {
          "name": "OutgoingNote",
          "type": "object",
          "constraints": {
            "required": [
              "id",
              "title",
              "text"
            ]
          },
          "children": {
            "id": {
              "type": "string",
              "constraints": {
                "maxLength": 36,
                "pattern": "^nte_[a-z0-9]{1,32}$",
                "patternName": "note id"
              },
              "description": "The public id of the note.",
              "examples": [
                "nte_1"
              ]
            },
            "title": {
              "type": "string",
              "constraints": {
                "minLength": 1,
                "maxLength": 200
              },
              "description": "The title of the note.",
              "examples": [
                "Shopping"
              ]
            },
            "text": {
              "type": "string",
              "constraints": {
                "maxLength": 10000
              },
              "description": "The text of the note.",
              "examples": [
                "Milk, bread and tea."
              ]
            }
          }
        }
      }
    }
  }
}
''',
  '__name___service/test/contracts_test.dart': r'''
import 'package:__name___service/__name___service.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  test('the contracts of the service agree with the snapshot in test/contracts', () {
    // The check reads the routes, the versions and the namespace from the app, the same as `cadence check`.
    expectAppSnapshots(expectPass(build__Name__App(toolingRoot())));
  });
}
''',
  '__name___service/test/get_note_test.dart': r'''
import 'package:__name___contracts/__name___contracts.dart';
import 'package:__name___service/__name___service.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/__name___app.dart';

void main() {
  final app = __nameCamel__App(
    dependencies: __Name__Deps.fake(notes: InMemoryNoteStore(const [Note(id: 'nte_1', title: 'Milk', text: 'Buy milk.')])),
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
    expect(await app.send(MkRequest.get('/notes/lamp')), hasIssue(code: '__name__.invalid_format', pointer: '/path/noteId'));
  });
}
''',
  '__name___service/test/routes_test.dart': r'''
import 'dart:convert';
import 'dart:io';

import 'package:dart_frog/dart_frog.dart';
import 'package:test/test.dart';

import '../routes/[...path].dart' as other_route;
import '../routes/_middleware.dart';
import '../routes/notes/[noteId].dart' as note_route;

/// Serves the routes of the service on dart_frog, as `dart_frog dev` routes them: `/notes/<id>` goes to the file
/// of the note, and each other path goes to the catch-all file.
void main() {
  late HttpServer server;
  late HttpClient client;

  setUp(() async {
    Future<Response> route(RequestContext context) {
      final segments = context.request.uri.pathSegments;
      return segments.length == 2 && segments.first == 'notes'
          ? note_route.onRequest(context, segments.last)
          : other_route.onRequest(context, context.request.uri.path);
    }

    server = await serve(middleware(route), InternetAddress.loopbackIPv4, 0);
    client = HttpClient();
  });

  tearDown(() async {
    client.close(force: true);
    await server.close(force: true);
  });

  Future<(int, Object?)> send(String method, String path) async {
    final response = await (await client.open(method, '127.0.0.1', server.port, path)).close();
    final text = await utf8.decodeStream(response);
    return (response.statusCode, text.isEmpty ? null : jsonDecode(text));
  }

  test('GET /notes/nte_1 gives the note of devRoot', () async {
    final (status, body) = await send('GET', '/notes/nte_1');
    expect(status, 200);
    expect(body, containsPair('title', 'Welcome'));
  });

  test('a method that the file does not serve gives 405', () async {
    expect((await send('DELETE', '/notes/nte_1')).$1, 405);
  });

  test('the catch-all route serves the OpenAPI document and the 404 of cadence', () async {
    final (status, document) = await send('GET', '/openapi.json');
    expect(status, 200);
    expect((document! as Map<String, Object?>)['paths'], contains('/notes/{noteId}'));
    expect((await send('GET', '/nothing')).$1, 404);
  });
}
''',
  '__name___service/test/support/__name___app.dart': r'''
/// The test fixture of the __name__ service.
library;

import 'package:__name___service/__name___service.dart';
import 'package:cadence_test/cadence_test.dart';

/// Makes an `MkApp` of the app that the service runs, from `build__Name__App`.
///
/// The test app has each setting of the builder: the routes, the authenticator, the security and the namespace.
/// Thus a setting that you add to `build__Name__App` is also in the tests. `MkApp.of` adds the parts of a test: the
/// logs, the clock, strict mode, and a fake store for each store that the routes need.
///
/// Each test starts with one call, for example `__nameCamel__App(dependencies: __Name__Deps.fake(notes: store))`.
///
/// - [dependencies]: the default is `__Name__Deps.fake()`, with an empty store in memory for each store.
MkApp<__Name__Deps> __nameCamel__App({__Name__Deps? dependencies}) =>
    MkApp.of(expectPass(build__Name__App(dependencies ?? __Name__Deps.fake())));
''',
  'analysis_options.yaml': r'''
# The analysis options of the __name__ service.
analyzer:
  language:
    strict-casts: true
    strict-inference: true
    strict-raw-types: true

formatter:
  page_width: 120

# The rules of cadence, for example no `throw` in a handler. The IDE shows them while you type.
# Restart the analysis server after you change the plugins.
plugins:
  cadence_lints:
    version: ^0.3.0
''',
  'gitignore': r'''
.dart_tool/
.dart_frog/
build/
''',
  'pubspec.yaml': r'''
name: __name___workspace
description: The workspace of the __name__ service.
publish_to: none

environment:
  sdk: ^3.11.0

workspace:
  - __name___contracts
  - __name___service
''',
});

/// The template of a service on AWS Lambda, for `cadence create --runtime lambda`.
const lambdaTemplate = ProjectTemplate('lambda', {
  '.github/workflows/ci.yaml': r'''
# Runs the checks of the __name__ service on each push and pull request.
#
# Each action is pinned by a full commit SHA, because a tag can move to other code. The comment gives the version.
name: ci

on:
  push:
  pull_request:

# The job only reads the repository.
permissions:
  contents: read

jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@11d5960a326750d5838078e36cf38b85af677262 # v4.4.0
        with:
          persist-credentials: false
      - uses: dart-lang/setup-dart@2286a0c042b44434fe26d292bbce8d34f7ec662b # v1.8.2
      - run: dart pub get
      - run: dart analyze
      - run: dart format --output=none --set-exit-if-changed .
      - run: dart pub global activate cadence_cli 0.10.0
      - run: cadence check
        working-directory: __name___service
      - run: dart test
        working-directory: __name___service
''',
  'README.md': r'''
# __name__

A cadence service on AWS Lambda, made with `cadence create --runtime lambda`.

- `__name___contracts`: the public contracts. A client can use this package.
- `__name___service`: the handlers, the stores, the app and `bin/bootstrap.dart`, the Lambda bootstrap.

## Run it on this machine

```sh
dart pub get
cd __name___service
cadence dev                    # serves on http://localhost:8080
cadence invoke event.json      # gives one Lambda event to the app through the Lambda adapter
```

## Check it

```sh
cadence check                  # in __name___service: all startup issues, the lints and the snapshots
dart test                      # in __name___service
```

## Deploy it

```sh
mkdir -p build
dart compile exe bin/bootstrap.dart -o build/bootstrap --target-os linux --target-arch arm64
cd build && zip function.zip bootstrap && cd ..
cadence infra export --format cdk        # or --format terraform: writes infra/
```

`infra/` has `cadence.infra.json` and a CDK construct or a Terraform module that reads it. Run the export again
after a change to the routes, the jobs or `lambda.functions` in `cadence.yaml`. The app keeps its notes in memory:
change `devRoot` in `lib/roots.dart` to a real store before you deploy it.

The files are yours. `cadence create` wrote them one time, and no command writes them again.
''',
  '__name___contracts/lib/__name___contracts.dart': r'''
/// The public contracts of the __name__ service.
library;

export 'notes/get_note.dart';
export 'notes/note_rules.dart';
export 'notes/outgoing_note.dart';
''',
  '__name___contracts/lib/notes/get_note.dart': r'''
/// The incoming contract and the endpoint of `GetNote`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'note_rules.dart';
import 'outgoing_note.dart';

/// A request for one note: the public id of the note.
// The starter writes this contract by hand, so that you see what the generator writes. For a new contract, use the
// generator.
// ignore: cadence_lints/prefer_generated_contracts
const incomingGetNote = RequestContract<String>(name: 'IncomingGetNote', read: _read);

Checked<String> _read(RequestReader r) {
  // A read gives a `Field`. If a read fails, the reader keeps the issue and continues.
  // Thus the response gives all the issues together.
  // `build` calls its function only if each read passed. Read `.value` only in that function.
  final noteId = r.path('noteId', NoteRules.id);
  return r.build(() => noteId.value);
}

/// `GET /notes/:noteId`: gets one note.
///
/// The handler gives `404` if there is no note with the id.
const getNote = Endpoint<String>.get(
  '/notes/:noteId',
  name: 'GetNote',
  incoming: incomingGetNote,
  authentication: Authentication.none,
  description: 'Fetch one note.',
  responses: {200: ResponseSpec.of(OutgoingNote.contract)},
  issues: {NotFound.info},
);
''',
  '__name___contracts/lib/notes/note_rules.dart': r'''
/// The rules of the fields of a note.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The rules of the fields of a note.
abstract final class NoteRules {
  /// The public id of a note, for example `nte_1`.
  static const id = TextRule(
    maxLength: 36,
    pattern: r'^nte_[a-z0-9]{1,32}$',
    patternName: 'note id',
    examples: ['nte_1'],
  );

  /// The title of a note: 1 to 200 characters.
  static const title = TextRule(minLength: 1, maxLength: 200, examples: ['Shopping']);

  /// The text of a note: 10 000 characters or fewer.
  static const text = TextRule(maxLength: 10000, examples: ['Milk, bread and tea.']);
}
''',
  '__name___contracts/lib/notes/outgoing_note.dart': r'''
/// The outgoing contract of a note.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'note_rules.dart';

/// A note in a response.
final class OutgoingNote {
  /// Makes the note.
  const OutgoingNote({required this.id, required this.title, required this.text});

  /// The public id of the note.
  final String id;

  /// The title of the note.
  final String title;

  /// The text of the note.
  final String text;

  /// The contract of a note.
  // The starter writes this contract by hand, so that you see what the generator writes. For a new contract, use the
  // generator.
  // ignore: cadence_lints/prefer_generated_contracts
  static const contract = Contract<OutgoingNote>(name: 'OutgoingNote', schema: ObjectRule(_read), toData: _toData);

  static Checked<OutgoingNote> _read(ObjectReader f) {
    final id = f.required('id', const Described(NoteRules.id, 'The public id of the note.'));
    final title = f.required('title', const Described(NoteRules.title, 'The title of the note.'));
    final text = f.required('text', const Described(NoteRules.text, 'The text of the note.'));
    return f.build(() => OutgoingNote(id: id.value, title: title.value, text: text.value));
  }

  static Object? _toData(OutgoingNote note) => {'id': note.id, 'title': note.title, 'text': note.text};

  @override
  bool operator ==(Object other) =>
      other is OutgoingNote && other.id == id && other.title == title && other.text == text;

  @override
  int get hashCode => Object.hash(id, title, text);

  @override
  String toString() => 'OutgoingNote($id, $title)';
}
''',
  '__name___contracts/pubspec.yaml': r'''
name: __name___contracts
description: The public contracts of the __name__ service.
publish_to: none

environment:
  sdk: ^3.11.0

resolution: workspace

dependencies:
  cadence_contract: ^0.12.0
''',
  '__name___service/bin/bootstrap.dart': r'''
/// The bootstrap of the __name__ service on AWS Lambda, with the custom runtime `provided.al2023`.
///
/// Build the binary for Lambda on arm64, and put it in a zip:
///
/// ```sh
/// mkdir -p build
/// dart compile exe bin/bootstrap.dart -o build/bootstrap --target-os linux --target-arch arm64
/// cd build && zip function.zip bootstrap
/// ```
///
/// The environment variable `CADENCE_SERVE` chooses the loop. The infrastructure of `cadence infra export` sets it:
///
/// - `http`, the default: the function serves the events of API Gateway, of a Function URL or of a load balancer.
/// - `jobs`: the function runs the jobs of SQS and of EventBridge Scheduler.
library;

import 'dart:io';

import 'package:__name___service/__name___service.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';

Future<void> main() async {
  final runtime = LambdaRuntime.fromEnvironment();
  final served = switch (Platform.environment['CADENCE_SERVE']) {
    'jobs' => runtime.serveJobs(init: () => build__Name__App(devRoot())),
    _ => runtime.serve(init: () => build__Name__App(devRoot())),
  };
  if (await served case Fail(:final issues)) {
    stderr.writeln(issues.describe());
    exit(1);
  }
}
''',
  '__name___service/cadence.yaml': r'''
# The configuration of the __name__ service for the `cadence` command.
app: package:__name___service/build___name___app.dart#build__Name__App
roots:
  tooling: package:__name___service/roots.dart#toolingRoot
  dev: package:__name___service/roots.dart#devRoot
''',
  '__name___service/lib/__name___deps.dart': r'''
/// The dependencies of the handlers of the __name__ service.
library;

import 'notes/note_store.dart';

/// The dependencies that the route factories get.
///
/// The service has no unit of work yet. Thus the root of the app is also the dependencies of each request. When
/// you add a database, give `App.build` a unit of work that binds the dependencies to each transaction.
final class __Name__Deps {
  /// Makes the dependencies.
  const __Name__Deps({required this.notes});

  /// Makes the dependencies of a test. Each store that you do not give is an empty store in memory.
  factory __Name__Deps.fake({NoteStore? notes}) => __Name__Deps(notes: notes ?? InMemoryNoteStore());

  /// The store of the notes.
  final NoteStore notes;
}
''',
  '__name___service/lib/__name___service.dart': r'''
/// The handlers, the stores and the app of the __name__ service.
library;

export '__name___deps.dart';
export 'build___name___app.dart';
export 'notes/get_note_handler.dart';
export 'notes/note.dart';
export 'notes/note_store.dart';
export 'roots.dart';
export 'routes.dart';
''',
  '__name___service/lib/build___name___app.dart': r'''
/// The app of the __name__ service.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '__name___deps.dart';
import 'routes.dart';

/// The namespace of the service. It takes the place of `cadence` in the issue codes of the framework, the
/// OpenAPI extensions and the paths of `cadence dev`, for example `__name__.not_found`.
///
/// Change the namespace only here. `build__Name__App` gives it to `App.build` and to `openApiRoutes`. The tests,
/// the logs, the traces and the `cadence` command read it from the app.
const serviceNamespace = '__name__';

/// Builds the app of the service from the [root]. Each runtime and the `cadence` command use this function.
///
/// The function does no I/O. If the configuration has an error, the result is a `Fail` with all issues.
///
/// - [auth]: the authenticator. The routes of the template need none.
/// - [security]: the security policy. The default is strict.
/// - [logs]: the log policy. `cadence dev` gives a text log.
Checked<SimpleApp<__Name__Deps>> build__Name__App(
  __Name__Deps root, {
  Authenticator<__Name__Deps>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
  LogPolicy? logs,
}) => App.build(
  routes: [
    ...serviceRoutes,
    // The OpenAPI document is at `/openapi.json`, and a page that shows it in a browser is at `/openapi`.
    // To serve only the document, give `ui: .none`.
    ...openApiRoutes(serviceRoutes, title: '__name___service', namespace: serviceNamespace),
  ],
  root: root,
  work: const UnitOfWork.none(reason: 'the stores of the template are in memory'),
  authenticator: auth,
  security: security,
  observability: logs == null ? const Observability.stdout() : Observability(logs: logs),
  namespace: serviceNamespace,
);
''',
  '__name___service/lib/notes/get_note_handler.dart': r'''
/// The handler of `GetNote`.
library;

import 'package:__name___contracts/__name___contracts.dart';
import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '../__name___deps.dart';
import 'note_store.dart';

/// Gives one note.
///
/// If the store fails, the reply has the issues of the store. If there is no note with the id, the reply is `404`.
/// The handler does not throw.
///
/// This handler is a class, to show each part of a handler: the route, the function that gets the dependencies, and
/// `handle`. A short handler with no gates can also be a function with `Route.handle`. See the page Handlers.
final class GetNoteHandler extends ActionHandler<String> {
  /// Makes the handler with the store of the notes.
  GetNoteHandler(this._notes);

  final NoteStore _notes;

  /// The route of `GetNote`.
  static const route = Route<String, __Name__Deps>.of(getNote, _create);

  static GetNoteHandler _create(__Name__Deps deps) => GetNoteHandler(deps.notes);

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (await _notes.findById(incoming)) {
    Fail(:final issues) => Reply.reject(issues),
    Pass(value: null) => Reply.fail(NotFound('note', incoming)),
    Pass(value: final note?) => Reply.ok(
      OutgoingNote.contract.of(OutgoingNote(id: note.id, title: note.title, text: note.text)),
    ),
  };
}
''',
  '__name___service/lib/notes/note.dart': r'''
/// The model of a note.
library;

/// A note of the service.
final class Note {
  /// Makes the note.
  const Note({required this.id, required this.title, required this.text});

  /// The public id, for example `nte_1`.
  final String id;

  /// The title.
  final String title;

  /// The text.
  final String text;
}
''',
  '__name___service/lib/notes/note_store.dart': r'''
/// The store of the notes.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'note.dart';

/// Keeps the notes.
abstract interface class NoteStore {
  /// Gives the note with the [id], or `null` if there is no note with the id.
  ///
  /// If the store fails, the result is a `Fail`. This method does not throw.
  Future<Checked<Note?>> findById(String id);
}

/// A [NoteStore] in memory.
final class InMemoryNoteStore implements NoteStore {
  /// Makes the store with the [notes].
  InMemoryNoteStore([Iterable<Note> notes = const []]) : _notes = {for (final note in notes) note.id: note};

  final Map<String, Note> _notes;

  @override
  Future<Checked<Note?>> findById(String id) async => Pass(_notes[id]);
}
''',
  '__name___service/lib/roots.dart': r'''
/// The roots that `cadence.yaml` names for the `cadence` command.
library;

import '__name___deps.dart';
import 'notes/note.dart';
import 'notes/note_store.dart';

/// Makes the root of the tooling commands, for example `cadence check`. It does no I/O.
__Name__Deps toolingRoot() => __Name__Deps.fake();

/// Makes the root of `cadence dev` and of `bin/server.dart`: a store in memory with one note, `nte_1`.
__Name__Deps devRoot() => __Name__Deps(
  notes: InMemoryNoteStore(const [Note(id: 'nte_1', title: 'Welcome', text: 'This note comes from devRoot.')]),
);
''',
  '__name___service/lib/routes.dart': r'''
/// The routes of the __name__ service.
library;

import 'package:cadence/cadence.dart';

import '__name___deps.dart';
import 'notes/get_note_handler.dart';

/// All routes of the service. Add the route of each new handler here.
const serviceRoutes = <Route<Object?, __Name__Deps>>[GetNoteHandler.route];
''',
  '__name___service/pubspec.yaml': r'''
name: __name___service
description: The handlers, the stores and the app of the __name__ service, on AWS Lambda.
publish_to: none

environment:
  sdk: ^3.11.0

resolution: workspace

dependencies:
  cadence: ^0.12.0
  cadence_contract: ^0.12.0
  cadence_lambda: ^0.5.0
  __name___contracts: any

dev_dependencies:
  cadence_shelf: ^0.12.0
  cadence_test: ^0.12.0
  test: ^1.31.1
''',
  '__name___service/test/contracts/v1.snapshot.json': r'''
{
  "GetNote": {
    "method": "GET",
    "path": "/notes/:noteId",
    "incoming": {
      "name": "IncomingGetNote",
      "type": "request",
      "constraints": {
        "body": "none"
      },
      "children": {
        "path": {
          "type": "object",
          "constraints": {
            "required": [
              "noteId"
            ]
          },
          "children": {
            "noteId": {
              "type": "string",
              "constraints": {
                "maxLength": 36,
                "pattern": "^nte_[a-z0-9]{1,32}$",
                "patternName": "note id"
              },
              "examples": [
                "nte_1"
              ]
            }
          }
        }
      }
    },
    "responses": {
      "200": {
        "body": {
          "name": "OutgoingNote",
          "type": "object",
          "constraints": {
            "required": [
              "id",
              "title",
              "text"
            ]
          },
          "children": {
            "id": {
              "type": "string",
              "constraints": {
                "maxLength": 36,
                "pattern": "^nte_[a-z0-9]{1,32}$",
                "patternName": "note id"
              },
              "description": "The public id of the note.",
              "examples": [
                "nte_1"
              ]
            },
            "title": {
              "type": "string",
              "constraints": {
                "minLength": 1,
                "maxLength": 200
              },
              "description": "The title of the note.",
              "examples": [
                "Shopping"
              ]
            },
            "text": {
              "type": "string",
              "constraints": {
                "maxLength": 10000
              },
              "description": "The text of the note.",
              "examples": [
                "Milk, bread and tea."
              ]
            }
          }
        }
      }
    }
  }
}
''',
  '__name___service/test/contracts_test.dart': r'''
import 'package:__name___service/__name___service.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  test('the contracts of the service agree with the snapshot in test/contracts', () {
    // The check reads the routes, the versions and the namespace from the app, the same as `cadence check`.
    expectAppSnapshots(expectPass(build__Name__App(toolingRoot())));
  });
}
''',
  '__name___service/test/get_note_test.dart': r'''
import 'package:__name___contracts/__name___contracts.dart';
import 'package:__name___service/__name___service.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/__name___app.dart';

void main() {
  final app = __nameCamel__App(
    dependencies: __Name__Deps.fake(notes: InMemoryNoteStore(const [Note(id: 'nte_1', title: 'Milk', text: 'Buy milk.')])),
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
    expect(await app.send(MkRequest.get('/notes/lamp')), hasIssue(code: '__name__.invalid_format', pointer: '/path/noteId'));
  });
}
''',
  '__name___service/test/lambda_event_test.dart': r'''
import 'package:__name___service/__name___service.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:test/test.dart';

/// An event of an HTTP API of API Gateway (payload 2.0) for `GET <path>`.
Map<String, Object?> event(String path) => {
  'version': '2.0',
  'routeKey': r'$default',
  'rawPath': path,
  'rawQueryString': '',
  'headers': {'accept': 'application/json', 'host': 'api.example.com'},
  'requestContext': {
    'http': {'method': 'GET', 'path': path, 'protocol': 'HTTP/1.1', 'sourceIp': '203.0.113.7'},
    'requestId': 'req-1',
    'routeKey': r'$default',
    'stage': r'$default',
  },
  'isBase64Encoded': false,
};

void main() {
  test('the Lambda adapter answers an API Gateway event', () async {
    final app = build__Name__App(devRoot()).valueOrNull!;
    final invocation = Invocation(
      requestId: 'test-1',
      deadline: DateTime.now().toUtc().add(const Duration(seconds: 30)),
      functionArn: 'arn:aws:lambda:ap-southeast-2:123456789012:function:__name__',
      payload: event('/notes/nte_1'),
    );
    final reply = (await LambdaRuntime.answer(app, EventFormats.auto(), invocation)).valueOrNull!;
    expect(reply.payload, isA<Map<String, Object?>>().having((payload) => payload['statusCode'], 'statusCode', 200));
  });
}
''',
  '__name___service/test/support/__name___app.dart': r'''
/// The test fixture of the __name__ service.
library;

import 'package:__name___service/__name___service.dart';
import 'package:cadence_test/cadence_test.dart';

/// Makes an `MkApp` of the app that the service runs, from `build__Name__App`.
///
/// The test app has each setting of the builder: the routes, the authenticator, the security and the namespace.
/// Thus a setting that you add to `build__Name__App` is also in the tests. `MkApp.of` adds the parts of a test: the
/// logs, the clock, strict mode, and a fake store for each store that the routes need.
///
/// Each test starts with one call, for example `__nameCamel__App(dependencies: __Name__Deps.fake(notes: store))`.
///
/// - [dependencies]: the default is `__Name__Deps.fake()`, with an empty store in memory for each store.
MkApp<__Name__Deps> __nameCamel__App({__Name__Deps? dependencies}) =>
    MkApp.of(expectPass(build__Name__App(dependencies ?? __Name__Deps.fake())));
''',
  'analysis_options.yaml': r'''
# The analysis options of the __name__ service.
analyzer:
  language:
    strict-casts: true
    strict-inference: true
    strict-raw-types: true

formatter:
  page_width: 120

# The rules of cadence, for example no `throw` in a handler. The IDE shows them while you type.
# Restart the analysis server after you change the plugins.
plugins:
  cadence_lints:
    version: ^0.3.0
''',
  'gitignore': r'''
.dart_tool/
build/
''',
  'pubspec.yaml': r'''
name: __name___workspace
description: The workspace of the __name__ service.
publish_to: none

environment:
  sdk: ^3.11.0

workspace:
  - __name___contracts
  - __name___service
''',
});

/// The template of a service on the cadence HTTP server, for `cadence create --runtime server`.
const serverTemplate = ProjectTemplate('server', {
  '.github/workflows/ci.yaml': r'''
# Runs the checks of the __name__ service on each push and pull request.
#
# Each action is pinned by a full commit SHA, because a tag can move to other code. The comment gives the version.
name: ci

on:
  push:
  pull_request:

# The job only reads the repository.
permissions:
  contents: read

jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@11d5960a326750d5838078e36cf38b85af677262 # v4.4.0
        with:
          persist-credentials: false
      - uses: dart-lang/setup-dart@2286a0c042b44434fe26d292bbce8d34f7ec662b # v1.8.2
      - run: dart pub get
      - run: dart analyze
      - run: dart format --output=none --set-exit-if-changed .
      - run: dart pub global activate cadence_cli 0.10.0
      - run: cadence check
        working-directory: __name___service
      - run: dart test
        working-directory: __name___service
''',
  'README.md': r'''
# __name__

A cadence service on the cadence HTTP server, made with `cadence create --runtime server`.

- `__name___contracts`: the public contracts. A client can use this package.
- `__name___service`: the handlers, the stores, the app and `bin/server.dart`.

## Run it

```sh
dart pub get
cd __name___service
dart run bin/server.dart       # serves on http://localhost:8080, with one worker process for each processor
curl http://localhost:8080/notes/nte_1
```

Set `PORT` for a different port, and `WORKERS` for a different number of worker processes. Each worker builds
its own app, so a store in memory is not shared between the workers. Change `devRoot` in `lib/roots.dart` to a real
store before you use more than one worker. Press Ctrl+C to stop the server: each worker lets its open requests
finish.

## Deploy it

```sh
dart compile exe bin/server.dart -o build/server
```

The compiled program starts its workers from itself. Put a proxy or the platform in front of it for TLS.

## Check it

```sh
cadence check                  # in __name___service: all startup issues, the lints and the snapshots
dart test                      # in __name___service
```

The files are yours. `cadence create` wrote them one time, and no command writes them again.
''',
  '__name___contracts/lib/__name___contracts.dart': r'''
/// The public contracts of the __name__ service.
library;

export 'notes/get_note.dart';
export 'notes/note_rules.dart';
export 'notes/outgoing_note.dart';
''',
  '__name___contracts/lib/notes/get_note.dart': r'''
/// The incoming contract and the endpoint of `GetNote`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'note_rules.dart';
import 'outgoing_note.dart';

/// A request for one note: the public id of the note.
// The starter writes this contract by hand, so that you see what the generator writes. For a new contract, use the
// generator.
// ignore: cadence_lints/prefer_generated_contracts
const incomingGetNote = RequestContract<String>(name: 'IncomingGetNote', read: _read);

Checked<String> _read(RequestReader r) {
  // A read gives a `Field`. If a read fails, the reader keeps the issue and continues.
  // Thus the response gives all the issues together.
  // `build` calls its function only if each read passed. Read `.value` only in that function.
  final noteId = r.path('noteId', NoteRules.id);
  return r.build(() => noteId.value);
}

/// `GET /notes/:noteId`: gets one note.
///
/// The handler gives `404` if there is no note with the id.
const getNote = Endpoint<String>.get(
  '/notes/:noteId',
  name: 'GetNote',
  incoming: incomingGetNote,
  authentication: Authentication.none,
  description: 'Fetch one note.',
  responses: {200: ResponseSpec.of(OutgoingNote.contract)},
  issues: {NotFound.info},
);
''',
  '__name___contracts/lib/notes/note_rules.dart': r'''
/// The rules of the fields of a note.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The rules of the fields of a note.
abstract final class NoteRules {
  /// The public id of a note, for example `nte_1`.
  static const id = TextRule(
    maxLength: 36,
    pattern: r'^nte_[a-z0-9]{1,32}$',
    patternName: 'note id',
    examples: ['nte_1'],
  );

  /// The title of a note: 1 to 200 characters.
  static const title = TextRule(minLength: 1, maxLength: 200, examples: ['Shopping']);

  /// The text of a note: 10 000 characters or fewer.
  static const text = TextRule(maxLength: 10000, examples: ['Milk, bread and tea.']);
}
''',
  '__name___contracts/lib/notes/outgoing_note.dart': r'''
/// The outgoing contract of a note.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'note_rules.dart';

/// A note in a response.
final class OutgoingNote {
  /// Makes the note.
  const OutgoingNote({required this.id, required this.title, required this.text});

  /// The public id of the note.
  final String id;

  /// The title of the note.
  final String title;

  /// The text of the note.
  final String text;

  /// The contract of a note.
  // The starter writes this contract by hand, so that you see what the generator writes. For a new contract, use the
  // generator.
  // ignore: cadence_lints/prefer_generated_contracts
  static const contract = Contract<OutgoingNote>(name: 'OutgoingNote', schema: ObjectRule(_read), toData: _toData);

  static Checked<OutgoingNote> _read(ObjectReader f) {
    final id = f.required('id', const Described(NoteRules.id, 'The public id of the note.'));
    final title = f.required('title', const Described(NoteRules.title, 'The title of the note.'));
    final text = f.required('text', const Described(NoteRules.text, 'The text of the note.'));
    return f.build(() => OutgoingNote(id: id.value, title: title.value, text: text.value));
  }

  static Object? _toData(OutgoingNote note) => {'id': note.id, 'title': note.title, 'text': note.text};

  @override
  bool operator ==(Object other) =>
      other is OutgoingNote && other.id == id && other.title == title && other.text == text;

  @override
  int get hashCode => Object.hash(id, title, text);

  @override
  String toString() => 'OutgoingNote($id, $title)';
}
''',
  '__name___contracts/pubspec.yaml': r'''
name: __name___contracts
description: The public contracts of the __name__ service.
publish_to: none

environment:
  sdk: ^3.11.0

resolution: workspace

dependencies:
  cadence_contract: ^0.12.0
''',
  '__name___service/bin/server.dart': r'''
/// Serves the __name__ service with the cadence HTTP server.
///
/// Run `dart run bin/server.dart`. The server listens on `localhost:8080`, and runs one worker process for each
/// processor. Set the environment variable `PORT` to use a different port, and `WORKERS` to use a different number
/// of workers. Press Ctrl+C to stop the server.
library;

import 'dart:io';

import 'package:__name___service/__name___service.dart';
import 'package:cadence_server/cadence_server.dart';

Future<void> main(List<String> args) => serveCadence(
  () async => build__Name__App(devRoot()),
  port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
  workers: int.tryParse(Platform.environment['WORKERS'] ?? ''),
  args: args,
);
''',
  '__name___service/cadence.yaml': r'''
# The configuration of the __name__ service for the `cadence` command.
app: package:__name___service/build___name___app.dart#build__Name__App
roots:
  tooling: package:__name___service/roots.dart#toolingRoot
  dev: package:__name___service/roots.dart#devRoot
''',
  '__name___service/lib/__name___deps.dart': r'''
/// The dependencies of the handlers of the __name__ service.
library;

import 'notes/note_store.dart';

/// The dependencies that the route factories get.
///
/// The service has no unit of work yet. Thus the root of the app is also the dependencies of each request. When
/// you add a database, give `App.build` a unit of work that binds the dependencies to each transaction.
final class __Name__Deps {
  /// Makes the dependencies.
  const __Name__Deps({required this.notes});

  /// Makes the dependencies of a test. Each store that you do not give is an empty store in memory.
  factory __Name__Deps.fake({NoteStore? notes}) => __Name__Deps(notes: notes ?? InMemoryNoteStore());

  /// The store of the notes.
  final NoteStore notes;
}
''',
  '__name___service/lib/__name___service.dart': r'''
/// The handlers, the stores and the app of the __name__ service.
library;

export '__name___deps.dart';
export 'build___name___app.dart';
export 'notes/get_note_handler.dart';
export 'notes/note.dart';
export 'notes/note_store.dart';
export 'roots.dart';
export 'routes.dart';
''',
  '__name___service/lib/build___name___app.dart': r'''
/// The app of the __name__ service.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '__name___deps.dart';
import 'routes.dart';

/// The namespace of the service. It takes the place of `cadence` in the issue codes of the framework, the
/// OpenAPI extensions and the paths of `cadence dev`, for example `__name__.not_found`.
///
/// Change the namespace only here. `build__Name__App` gives it to `App.build` and to `openApiRoutes`. The tests,
/// the logs, the traces and the `cadence` command read it from the app.
const serviceNamespace = '__name__';

/// Builds the app of the service from the [root]. Each runtime and the `cadence` command use this function.
///
/// The function does no I/O. If the configuration has an error, the result is a `Fail` with all issues.
///
/// - [auth]: the authenticator. The routes of the template need none.
/// - [security]: the security policy. The default is strict.
/// - [logs]: the log policy. `cadence dev` gives a text log.
Checked<SimpleApp<__Name__Deps>> build__Name__App(
  __Name__Deps root, {
  Authenticator<__Name__Deps>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
  LogPolicy? logs,
}) => App.build(
  routes: [
    ...serviceRoutes,
    // The OpenAPI document is at `/openapi.json`, and a page that shows it in a browser is at `/openapi`.
    // To serve only the document, give `ui: .none`.
    ...openApiRoutes(serviceRoutes, title: '__name___service', namespace: serviceNamespace),
  ],
  root: root,
  work: const UnitOfWork.none(reason: 'the stores of the template are in memory'),
  authenticator: auth,
  security: security,
  observability: logs == null ? const Observability.stdout() : Observability(logs: logs),
  namespace: serviceNamespace,
);
''',
  '__name___service/lib/notes/get_note_handler.dart': r'''
/// The handler of `GetNote`.
library;

import 'package:__name___contracts/__name___contracts.dart';
import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '../__name___deps.dart';
import 'note_store.dart';

/// Gives one note.
///
/// If the store fails, the reply has the issues of the store. If there is no note with the id, the reply is `404`.
/// The handler does not throw.
///
/// This handler is a class, to show each part of a handler: the route, the function that gets the dependencies, and
/// `handle`. A short handler with no gates can also be a function with `Route.handle`. See the page Handlers.
final class GetNoteHandler extends ActionHandler<String> {
  /// Makes the handler with the store of the notes.
  GetNoteHandler(this._notes);

  final NoteStore _notes;

  /// The route of `GetNote`.
  static const route = Route<String, __Name__Deps>.of(getNote, _create);

  static GetNoteHandler _create(__Name__Deps deps) => GetNoteHandler(deps.notes);

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (await _notes.findById(incoming)) {
    Fail(:final issues) => Reply.reject(issues),
    Pass(value: null) => Reply.fail(NotFound('note', incoming)),
    Pass(value: final note?) => Reply.ok(
      OutgoingNote.contract.of(OutgoingNote(id: note.id, title: note.title, text: note.text)),
    ),
  };
}
''',
  '__name___service/lib/notes/note.dart': r'''
/// The model of a note.
library;

/// A note of the service.
final class Note {
  /// Makes the note.
  const Note({required this.id, required this.title, required this.text});

  /// The public id, for example `nte_1`.
  final String id;

  /// The title.
  final String title;

  /// The text.
  final String text;
}
''',
  '__name___service/lib/notes/note_store.dart': r'''
/// The store of the notes.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'note.dart';

/// Keeps the notes.
abstract interface class NoteStore {
  /// Gives the note with the [id], or `null` if there is no note with the id.
  ///
  /// If the store fails, the result is a `Fail`. This method does not throw.
  Future<Checked<Note?>> findById(String id);
}

/// A [NoteStore] in memory.
final class InMemoryNoteStore implements NoteStore {
  /// Makes the store with the [notes].
  InMemoryNoteStore([Iterable<Note> notes = const []]) : _notes = {for (final note in notes) note.id: note};

  final Map<String, Note> _notes;

  @override
  Future<Checked<Note?>> findById(String id) async => Pass(_notes[id]);
}
''',
  '__name___service/lib/roots.dart': r'''
/// The roots that `cadence.yaml` names for the `cadence` command.
library;

import '__name___deps.dart';
import 'notes/note.dart';
import 'notes/note_store.dart';

/// Makes the root of the tooling commands, for example `cadence check`. It does no I/O.
__Name__Deps toolingRoot() => __Name__Deps.fake();

/// Makes the root of `cadence dev` and of `bin/server.dart`: a store in memory with one note, `nte_1`.
__Name__Deps devRoot() => __Name__Deps(
  notes: InMemoryNoteStore(const [Note(id: 'nte_1', title: 'Welcome', text: 'This note comes from devRoot.')]),
);
''',
  '__name___service/lib/routes.dart': r'''
/// The routes of the __name__ service.
library;

import 'package:cadence/cadence.dart';

import '__name___deps.dart';
import 'notes/get_note_handler.dart';

/// All routes of the service. Add the route of each new handler here.
const serviceRoutes = <Route<Object?, __Name__Deps>>[GetNoteHandler.route];
''',
  '__name___service/pubspec.yaml': r'''
name: __name___service
description: The handlers, the stores and the app of the __name__ service, on the cadence HTTP server.
publish_to: none

environment:
  sdk: ^3.11.0

resolution: workspace

dependencies:
  cadence: ^0.12.0
  cadence_contract: ^0.12.0
  cadence_server: ^0.5.0
  __name___contracts: any

dev_dependencies:
  cadence_test: ^0.12.0
  test: ^1.31.1
''',
  '__name___service/test/contracts/v1.snapshot.json': r'''
{
  "GetNote": {
    "method": "GET",
    "path": "/notes/:noteId",
    "incoming": {
      "name": "IncomingGetNote",
      "type": "request",
      "constraints": {
        "body": "none"
      },
      "children": {
        "path": {
          "type": "object",
          "constraints": {
            "required": [
              "noteId"
            ]
          },
          "children": {
            "noteId": {
              "type": "string",
              "constraints": {
                "maxLength": 36,
                "pattern": "^nte_[a-z0-9]{1,32}$",
                "patternName": "note id"
              },
              "examples": [
                "nte_1"
              ]
            }
          }
        }
      }
    },
    "responses": {
      "200": {
        "body": {
          "name": "OutgoingNote",
          "type": "object",
          "constraints": {
            "required": [
              "id",
              "title",
              "text"
            ]
          },
          "children": {
            "id": {
              "type": "string",
              "constraints": {
                "maxLength": 36,
                "pattern": "^nte_[a-z0-9]{1,32}$",
                "patternName": "note id"
              },
              "description": "The public id of the note.",
              "examples": [
                "nte_1"
              ]
            },
            "title": {
              "type": "string",
              "constraints": {
                "minLength": 1,
                "maxLength": 200
              },
              "description": "The title of the note.",
              "examples": [
                "Shopping"
              ]
            },
            "text": {
              "type": "string",
              "constraints": {
                "maxLength": 10000
              },
              "description": "The text of the note.",
              "examples": [
                "Milk, bread and tea."
              ]
            }
          }
        }
      }
    }
  }
}
''',
  '__name___service/test/contracts_test.dart': r'''
import 'package:__name___service/__name___service.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  test('the contracts of the service agree with the snapshot in test/contracts', () {
    // The check reads the routes, the versions and the namespace from the app, the same as `cadence check`.
    expectAppSnapshots(expectPass(build__Name__App(toolingRoot())));
  });
}
''',
  '__name___service/test/get_note_test.dart': r'''
import 'package:__name___contracts/__name___contracts.dart';
import 'package:__name___service/__name___service.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/__name___app.dart';

void main() {
  final app = __nameCamel__App(
    dependencies: __Name__Deps.fake(notes: InMemoryNoteStore(const [Note(id: 'nte_1', title: 'Milk', text: 'Buy milk.')])),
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
    expect(await app.send(MkRequest.get('/notes/lamp')), hasIssue(code: '__name__.invalid_format', pointer: '/path/noteId'));
  });
}
''',
  '__name___service/test/server_test.dart': r'''
import 'dart:io';

import 'package:__name___service/__name___service.dart';
import 'package:cadence_server/cadence_server.dart';
import 'package:test/test.dart';

void main() {
  test('one worker serves GET /notes/nte_1 over HTTP', () async {
    final app = build__Name__App(devRoot()).valueOrNull!;
    final worker = (await ServerWorker.start(app, host: InternetAddress.loopbackIPv4, port: 0)).valueOrNull!;
    addTearDown(worker.stop);
    final client = HttpClient();
    addTearDown(client.close);
    final response = await (await client.getUrl(worker.uri.resolve('/notes/nte_1'))).close();
    await response.drain<void>();
    expect(response.statusCode, 200);
  });
}
''',
  '__name___service/test/support/__name___app.dart': r'''
/// The test fixture of the __name__ service.
library;

import 'package:__name___service/__name___service.dart';
import 'package:cadence_test/cadence_test.dart';

/// Makes an `MkApp` of the app that the service runs, from `build__Name__App`.
///
/// The test app has each setting of the builder: the routes, the authenticator, the security and the namespace.
/// Thus a setting that you add to `build__Name__App` is also in the tests. `MkApp.of` adds the parts of a test: the
/// logs, the clock, strict mode, and a fake store for each store that the routes need.
///
/// Each test starts with one call, for example `__nameCamel__App(dependencies: __Name__Deps.fake(notes: store))`.
///
/// - [dependencies]: the default is `__Name__Deps.fake()`, with an empty store in memory for each store.
MkApp<__Name__Deps> __nameCamel__App({__Name__Deps? dependencies}) =>
    MkApp.of(expectPass(build__Name__App(dependencies ?? __Name__Deps.fake())));
''',
  'analysis_options.yaml': r'''
# The analysis options of the __name__ service.
analyzer:
  language:
    strict-casts: true
    strict-inference: true
    strict-raw-types: true

formatter:
  page_width: 120

# The rules of cadence, for example no `throw` in a handler. The IDE shows them while you type.
# Restart the analysis server after you change the plugins.
plugins:
  cadence_lints:
    version: ^0.3.0
''',
  'gitignore': r'''
.dart_tool/
build/
''',
  'pubspec.yaml': r'''
name: __name___workspace
description: The workspace of the __name__ service.
publish_to: none

environment:
  sdk: ^3.11.0

workspace:
  - __name___contracts
  - __name___service
''',
});

/// The template of a service on relic, for `cadence create --runtime relic`.
const relicTemplate = ProjectTemplate('relic', {
  '.github/workflows/ci.yaml': r'''
# Runs the checks of the __name__ service on each push and pull request.
#
# Each action is pinned by a full commit SHA, because a tag can move to other code. The comment gives the version.
name: ci

on:
  push:
  pull_request:

# The job only reads the repository.
permissions:
  contents: read

jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@11d5960a326750d5838078e36cf38b85af677262 # v4.4.0
        with:
          persist-credentials: false
      - uses: dart-lang/setup-dart@2286a0c042b44434fe26d292bbce8d34f7ec662b # v1.8.2
      - run: dart pub get
      - run: dart analyze
      - run: dart format --output=none --set-exit-if-changed .
      - run: dart pub global activate cadence_cli 0.10.0
      - run: cadence check
        working-directory: __name___service
      - run: dart test
        working-directory: __name___service
''',
  'README.md': r'''
# __name__

A cadence service on [relic](https://pub.dev/packages/relic), made with `cadence create --runtime relic`.

- `__name___contracts`: the public contracts. A client can use this package.
- `__name___service`: the handlers, the stores, the app and `bin/server.dart`.

## Run it

```sh
dart pub get
cd __name___service
dart run bin/server.dart       # serves on http://localhost:8080
curl http://localhost:8080/notes/nte_1
```

Set `PORT` for a different port. Press Ctrl+C to stop the server: the open requests finish first. To serve
other relic routes beside the app, for example static files, use `RelicApp.mountCadence`.

## Check it

```sh
cadence check                  # in __name___service: all startup issues, the lints and the snapshots
dart test                      # in __name___service
```

The files are yours. `cadence create` wrote them one time, and no command writes them again.
''',
  '__name___contracts/lib/__name___contracts.dart': r'''
/// The public contracts of the __name__ service.
library;

export 'notes/get_note.dart';
export 'notes/note_rules.dart';
export 'notes/outgoing_note.dart';
''',
  '__name___contracts/lib/notes/get_note.dart': r'''
/// The incoming contract and the endpoint of `GetNote`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'note_rules.dart';
import 'outgoing_note.dart';

/// A request for one note: the public id of the note.
// The starter writes this contract by hand, so that you see what the generator writes. For a new contract, use the
// generator.
// ignore: cadence_lints/prefer_generated_contracts
const incomingGetNote = RequestContract<String>(name: 'IncomingGetNote', read: _read);

Checked<String> _read(RequestReader r) {
  // A read gives a `Field`. If a read fails, the reader keeps the issue and continues.
  // Thus the response gives all the issues together.
  // `build` calls its function only if each read passed. Read `.value` only in that function.
  final noteId = r.path('noteId', NoteRules.id);
  return r.build(() => noteId.value);
}

/// `GET /notes/:noteId`: gets one note.
///
/// The handler gives `404` if there is no note with the id.
const getNote = Endpoint<String>.get(
  '/notes/:noteId',
  name: 'GetNote',
  incoming: incomingGetNote,
  authentication: Authentication.none,
  description: 'Fetch one note.',
  responses: {200: ResponseSpec.of(OutgoingNote.contract)},
  issues: {NotFound.info},
);
''',
  '__name___contracts/lib/notes/note_rules.dart': r'''
/// The rules of the fields of a note.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// The rules of the fields of a note.
abstract final class NoteRules {
  /// The public id of a note, for example `nte_1`.
  static const id = TextRule(
    maxLength: 36,
    pattern: r'^nte_[a-z0-9]{1,32}$',
    patternName: 'note id',
    examples: ['nte_1'],
  );

  /// The title of a note: 1 to 200 characters.
  static const title = TextRule(minLength: 1, maxLength: 200, examples: ['Shopping']);

  /// The text of a note: 10 000 characters or fewer.
  static const text = TextRule(maxLength: 10000, examples: ['Milk, bread and tea.']);
}
''',
  '__name___contracts/lib/notes/outgoing_note.dart': r'''
/// The outgoing contract of a note.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'note_rules.dart';

/// A note in a response.
final class OutgoingNote {
  /// Makes the note.
  const OutgoingNote({required this.id, required this.title, required this.text});

  /// The public id of the note.
  final String id;

  /// The title of the note.
  final String title;

  /// The text of the note.
  final String text;

  /// The contract of a note.
  // The starter writes this contract by hand, so that you see what the generator writes. For a new contract, use the
  // generator.
  // ignore: cadence_lints/prefer_generated_contracts
  static const contract = Contract<OutgoingNote>(name: 'OutgoingNote', schema: ObjectRule(_read), toData: _toData);

  static Checked<OutgoingNote> _read(ObjectReader f) {
    final id = f.required('id', const Described(NoteRules.id, 'The public id of the note.'));
    final title = f.required('title', const Described(NoteRules.title, 'The title of the note.'));
    final text = f.required('text', const Described(NoteRules.text, 'The text of the note.'));
    return f.build(() => OutgoingNote(id: id.value, title: title.value, text: text.value));
  }

  static Object? _toData(OutgoingNote note) => {'id': note.id, 'title': note.title, 'text': note.text};

  @override
  bool operator ==(Object other) =>
      other is OutgoingNote && other.id == id && other.title == title && other.text == text;

  @override
  int get hashCode => Object.hash(id, title, text);

  @override
  String toString() => 'OutgoingNote($id, $title)';
}
''',
  '__name___contracts/pubspec.yaml': r'''
name: __name___contracts
description: The public contracts of the __name__ service.
publish_to: none

environment:
  sdk: ^3.11.0

resolution: workspace

dependencies:
  cadence_contract: ^0.12.0
''',
  '__name___service/bin/server.dart': r'''
/// Serves the __name__ service with relic.
///
/// Run `dart run bin/server.dart`. The server listens on `localhost:8080`. Set the environment variable `PORT` to
/// use a different port. Press Ctrl+C to stop the server.
library;

import 'dart:io';

import 'package:__name___service/__name___service.dart';
import 'package:cadence_relic/cadence_relic.dart';

Future<void> main() => serveRelic(
  () async => build__Name__App(devRoot()),
  port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
);
''',
  '__name___service/cadence.yaml': r'''
# The configuration of the __name__ service for the `cadence` command.
app: package:__name___service/build___name___app.dart#build__Name__App
roots:
  tooling: package:__name___service/roots.dart#toolingRoot
  dev: package:__name___service/roots.dart#devRoot
''',
  '__name___service/lib/__name___deps.dart': r'''
/// The dependencies of the handlers of the __name__ service.
library;

import 'notes/note_store.dart';

/// The dependencies that the route factories get.
///
/// The service has no unit of work yet. Thus the root of the app is also the dependencies of each request. When
/// you add a database, give `App.build` a unit of work that binds the dependencies to each transaction.
final class __Name__Deps {
  /// Makes the dependencies.
  const __Name__Deps({required this.notes});

  /// Makes the dependencies of a test. Each store that you do not give is an empty store in memory.
  factory __Name__Deps.fake({NoteStore? notes}) => __Name__Deps(notes: notes ?? InMemoryNoteStore());

  /// The store of the notes.
  final NoteStore notes;
}
''',
  '__name___service/lib/__name___service.dart': r'''
/// The handlers, the stores and the app of the __name__ service.
library;

export '__name___deps.dart';
export 'build___name___app.dart';
export 'notes/get_note_handler.dart';
export 'notes/note.dart';
export 'notes/note_store.dart';
export 'roots.dart';
export 'routes.dart';
''',
  '__name___service/lib/build___name___app.dart': r'''
/// The app of the __name__ service.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '__name___deps.dart';
import 'routes.dart';

/// The namespace of the service. It takes the place of `cadence` in the issue codes of the framework, the
/// OpenAPI extensions and the paths of `cadence dev`, for example `__name__.not_found`.
///
/// Change the namespace only here. `build__Name__App` gives it to `App.build` and to `openApiRoutes`. The tests,
/// the logs, the traces and the `cadence` command read it from the app.
const serviceNamespace = '__name__';

/// Builds the app of the service from the [root]. Each runtime and the `cadence` command use this function.
///
/// The function does no I/O. If the configuration has an error, the result is a `Fail` with all issues.
///
/// - [auth]: the authenticator. The routes of the template need none.
/// - [security]: the security policy. The default is strict.
/// - [logs]: the log policy. `cadence dev` gives a text log.
Checked<SimpleApp<__Name__Deps>> build__Name__App(
  __Name__Deps root, {
  Authenticator<__Name__Deps>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
  LogPolicy? logs,
}) => App.build(
  routes: [
    ...serviceRoutes,
    // The OpenAPI document is at `/openapi.json`, and a page that shows it in a browser is at `/openapi`.
    // To serve only the document, give `ui: .none`.
    ...openApiRoutes(serviceRoutes, title: '__name___service', namespace: serviceNamespace),
  ],
  root: root,
  work: const UnitOfWork.none(reason: 'the stores of the template are in memory'),
  authenticator: auth,
  security: security,
  observability: logs == null ? const Observability.stdout() : Observability(logs: logs),
  namespace: serviceNamespace,
);
''',
  '__name___service/lib/notes/get_note_handler.dart': r'''
/// The handler of `GetNote`.
library;

import 'package:__name___contracts/__name___contracts.dart';
import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '../__name___deps.dart';
import 'note_store.dart';

/// Gives one note.
///
/// If the store fails, the reply has the issues of the store. If there is no note with the id, the reply is `404`.
/// The handler does not throw.
///
/// This handler is a class, to show each part of a handler: the route, the function that gets the dependencies, and
/// `handle`. A short handler with no gates can also be a function with `Route.handle`. See the page Handlers.
final class GetNoteHandler extends ActionHandler<String> {
  /// Makes the handler with the store of the notes.
  GetNoteHandler(this._notes);

  final NoteStore _notes;

  /// The route of `GetNote`.
  static const route = Route<String, __Name__Deps>.of(getNote, _create);

  static GetNoteHandler _create(__Name__Deps deps) => GetNoteHandler(deps.notes);

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (await _notes.findById(incoming)) {
    Fail(:final issues) => Reply.reject(issues),
    Pass(value: null) => Reply.fail(NotFound('note', incoming)),
    Pass(value: final note?) => Reply.ok(
      OutgoingNote.contract.of(OutgoingNote(id: note.id, title: note.title, text: note.text)),
    ),
  };
}
''',
  '__name___service/lib/notes/note.dart': r'''
/// The model of a note.
library;

/// A note of the service.
final class Note {
  /// Makes the note.
  const Note({required this.id, required this.title, required this.text});

  /// The public id, for example `nte_1`.
  final String id;

  /// The title.
  final String title;

  /// The text.
  final String text;
}
''',
  '__name___service/lib/notes/note_store.dart': r'''
/// The store of the notes.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'note.dart';

/// Keeps the notes.
abstract interface class NoteStore {
  /// Gives the note with the [id], or `null` if there is no note with the id.
  ///
  /// If the store fails, the result is a `Fail`. This method does not throw.
  Future<Checked<Note?>> findById(String id);
}

/// A [NoteStore] in memory.
final class InMemoryNoteStore implements NoteStore {
  /// Makes the store with the [notes].
  InMemoryNoteStore([Iterable<Note> notes = const []]) : _notes = {for (final note in notes) note.id: note};

  final Map<String, Note> _notes;

  @override
  Future<Checked<Note?>> findById(String id) async => Pass(_notes[id]);
}
''',
  '__name___service/lib/roots.dart': r'''
/// The roots that `cadence.yaml` names for the `cadence` command.
library;

import '__name___deps.dart';
import 'notes/note.dart';
import 'notes/note_store.dart';

/// Makes the root of the tooling commands, for example `cadence check`. It does no I/O.
__Name__Deps toolingRoot() => __Name__Deps.fake();

/// Makes the root of `cadence dev` and of `bin/server.dart`: a store in memory with one note, `nte_1`.
__Name__Deps devRoot() => __Name__Deps(
  notes: InMemoryNoteStore(const [Note(id: 'nte_1', title: 'Welcome', text: 'This note comes from devRoot.')]),
);
''',
  '__name___service/lib/routes.dart': r'''
/// The routes of the __name__ service.
library;

import 'package:cadence/cadence.dart';

import '__name___deps.dart';
import 'notes/get_note_handler.dart';

/// All routes of the service. Add the route of each new handler here.
const serviceRoutes = <Route<Object?, __Name__Deps>>[GetNoteHandler.route];
''',
  '__name___service/pubspec.yaml': r'''
name: __name___service
description: The handlers, the stores and the app of the __name__ service, on relic.
publish_to: none

environment:
  sdk: ^3.11.0

resolution: workspace

dependencies:
  cadence: ^0.12.0
  cadence_contract: ^0.12.0
  cadence_relic: ^0.6.0
  __name___contracts: any

dev_dependencies:
  cadence_test: ^0.12.0
  test: ^1.31.1
''',
  '__name___service/test/contracts/v1.snapshot.json': r'''
{
  "GetNote": {
    "method": "GET",
    "path": "/notes/:noteId",
    "incoming": {
      "name": "IncomingGetNote",
      "type": "request",
      "constraints": {
        "body": "none"
      },
      "children": {
        "path": {
          "type": "object",
          "constraints": {
            "required": [
              "noteId"
            ]
          },
          "children": {
            "noteId": {
              "type": "string",
              "constraints": {
                "maxLength": 36,
                "pattern": "^nte_[a-z0-9]{1,32}$",
                "patternName": "note id"
              },
              "examples": [
                "nte_1"
              ]
            }
          }
        }
      }
    },
    "responses": {
      "200": {
        "body": {
          "name": "OutgoingNote",
          "type": "object",
          "constraints": {
            "required": [
              "id",
              "title",
              "text"
            ]
          },
          "children": {
            "id": {
              "type": "string",
              "constraints": {
                "maxLength": 36,
                "pattern": "^nte_[a-z0-9]{1,32}$",
                "patternName": "note id"
              },
              "description": "The public id of the note.",
              "examples": [
                "nte_1"
              ]
            },
            "title": {
              "type": "string",
              "constraints": {
                "minLength": 1,
                "maxLength": 200
              },
              "description": "The title of the note.",
              "examples": [
                "Shopping"
              ]
            },
            "text": {
              "type": "string",
              "constraints": {
                "maxLength": 10000
              },
              "description": "The text of the note.",
              "examples": [
                "Milk, bread and tea."
              ]
            }
          }
        }
      }
    }
  }
}
''',
  '__name___service/test/contracts_test.dart': r'''
import 'package:__name___service/__name___service.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  test('the contracts of the service agree with the snapshot in test/contracts', () {
    // The check reads the routes, the versions and the namespace from the app, the same as `cadence check`.
    expectAppSnapshots(expectPass(build__Name__App(toolingRoot())));
  });
}
''',
  '__name___service/test/get_note_test.dart': r'''
import 'package:__name___contracts/__name___contracts.dart';
import 'package:__name___service/__name___service.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/__name___app.dart';

void main() {
  final app = __nameCamel__App(
    dependencies: __Name__Deps.fake(notes: InMemoryNoteStore(const [Note(id: 'nte_1', title: 'Milk', text: 'Buy milk.')])),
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
    expect(await app.send(MkRequest.get('/notes/lamp')), hasIssue(code: '__name__.invalid_format', pointer: '/path/noteId'));
  });
}
''',
  '__name___service/test/server_test.dart': r'''
import 'dart:io';

import 'package:__name___service/__name___service.dart';
import 'package:cadence_relic/cadence_relic.dart';
import 'package:test/test.dart';

void main() {
  test('relic serves GET /notes/nte_1 over HTTP', () async {
    final server = (await startRelic(() async => build__Name__App(devRoot()), port: 0)).valueOrNull!;
    addTearDown(server.close);
    final client = HttpClient();
    addTearDown(client.close);
    final response = await (await client.getUrl(server.uri.resolve('/notes/nte_1'))).close();
    await response.drain<void>();
    expect(response.statusCode, 200);
    expect(await server.stop(), isTrue);
  });
}
''',
  '__name___service/test/support/__name___app.dart': r'''
/// The test fixture of the __name__ service.
library;

import 'package:__name___service/__name___service.dart';
import 'package:cadence_test/cadence_test.dart';

/// Makes an `MkApp` of the app that the service runs, from `build__Name__App`.
///
/// The test app has each setting of the builder: the routes, the authenticator, the security and the namespace.
/// Thus a setting that you add to `build__Name__App` is also in the tests. `MkApp.of` adds the parts of a test: the
/// logs, the clock, strict mode, and a fake store for each store that the routes need.
///
/// Each test starts with one call, for example `__nameCamel__App(dependencies: __Name__Deps.fake(notes: store))`.
///
/// - [dependencies]: the default is `__Name__Deps.fake()`, with an empty store in memory for each store.
MkApp<__Name__Deps> __nameCamel__App({__Name__Deps? dependencies}) =>
    MkApp.of(expectPass(build__Name__App(dependencies ?? __Name__Deps.fake())));
''',
  'analysis_options.yaml': r'''
# The analysis options of the __name__ service.
analyzer:
  language:
    strict-casts: true
    strict-inference: true
    strict-raw-types: true

formatter:
  page_width: 120

# The rules of cadence, for example no `throw` in a handler. The IDE shows them while you type.
# Restart the analysis server after you change the plugins.
plugins:
  cadence_lints:
    version: ^0.3.0
''',
  'gitignore': r'''
.dart_tool/
build/
''',
  'pubspec.yaml': r'''
name: __name___workspace
description: The workspace of the __name__ service.
publish_to: none

environment:
  sdk: ^3.11.0

workspace:
  - __name___contracts
  - __name___service
''',
});
