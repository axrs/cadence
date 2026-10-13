// GENERATED CODE. Do not change this file. Run tool/bundle_templates.dart to write it again.

import 'project_template.dart';

/// The template of a service on shelf, for `cadence create --runtime shelf`.
const shelfTemplate = ProjectTemplate('shelf', {
  '.github/workflows/ci.yaml': r'''
# Runs the checks of the __name__ service on each push and pull request.
name: ci

on:
  push:
  pull_request:

jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: dart-lang/setup-dart@v1
      - run: dart pub get
      - run: dart analyze
      - run: dart format --output=none --set-exit-if-changed .
      - run: dart pub global activate cadence_cli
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
const incomingGetNote = RequestContract<String>(name: 'IncomingGetNote', read: _read);

Checked<String> _read(RequestReader r) {
  final noteId = r.path('noteId', NoteRules.id);
  return r.build(() => noteId());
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
  static const id = TextRule(pattern: r'^nte_[a-z0-9]{1,32}$', patternName: 'note id', examples: ['nte_1']);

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
  static const contract = Contract<OutgoingNote>(name: 'OutgoingNote', schema: ObjectRule(_read), toData: _toData);

  static Checked<OutgoingNote> _read(ObjectReader f) {
    final id = f.required('id', const Described(NoteRules.id, 'The public id of the note.'));
    final title = f.required('title', const Described(NoteRules.title, 'The title of the note.'));
    final text = f.required('text', const Described(NoteRules.text, 'The text of the note.'));
    return f.build(() => OutgoingNote(id: id(), title: title(), text: text()));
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
  sdk: ^3.10.7

resolution: workspace

dependencies:
  cadence_contract: ^0.5.0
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
  factory __Name__Deps.fake({NoteStore? notes}) => __Name__Deps(notes: notes ?? MemoryNoteStore());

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

/// Builds the app of the service from the [root]. Each runtime and the `cadence` command use this function.
///
/// The function does no I/O. If the configuration has an error, the result is a `Fail` with all issues.
///
/// - [auth]: the authenticator. The routes of the template need none.
/// - [security]: the security policy. The default is strict.
/// - [logs]: the log policy. `cadence dev` gives a text log.
Checked<App<__Name__Deps, __Name__Deps>> build__Name__App(
  __Name__Deps root, {
  Authenticator<__Name__Deps>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
  LogPolicy? logs,
}) => App.build<__Name__Deps, __Name__Deps>(
  routes: [...serviceRoutes, ...openApiRoutes(serviceRoutes, title: '__name___service')],
  root: root,
  work: const UnitOfWork.none(reason: 'the stores of the template are in memory'),
  authenticator: auth,
  security: security,
  observability: logs == null ? const Observability.stdout() : Observability(logs: logs),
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
final class MemoryNoteStore implements NoteStore {
  /// Makes the store with the [notes].
  MemoryNoteStore([Iterable<Note> notes = const []]) : _notes = {for (final note in notes) note.id: note};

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
  notes: MemoryNoteStore(const [Note(id: 'nte_1', title: 'Welcome', text: 'This note comes from devRoot.')]),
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
  sdk: ^3.10.7

resolution: workspace

dependencies:
  cadence: ^0.5.0
  cadence_contract: ^0.5.0
  cadence_shelf: ^0.5.0
  __name___contracts: any

dev_dependencies:
  cadence_test: ^0.5.0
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
    expectContractSnapshots(serviceRoutes);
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
    dependencies: __Name__Deps.fake(notes: MemoryNoteStore(const [Note(id: 'nte_1', title: 'Milk', text: 'Buy milk.')])),
  );

  test('200 with the note', () async {
    final res = await app.send(MkRequest.get('/notes/nte_1'));
    expect(res, allOf(hasStatus(200), hasContract(OutgoingNote.contract)));
    expect(res.data, {'id': 'nte_1', 'title': 'Milk', 'text': 'Buy milk.'});
  });

  test('404 if there is no note with the id', () async {
    expect(await app.send(MkRequest.get('/notes/nte_2')), hasProblem(status: 404));
  });

  test('400 if the id is not a note id', () async {
    expect(await app.send(MkRequest.get('/notes/lamp')), hasIssue(code: 'cadence.invalid_format', pointer: '/path/noteId'));
  });
}
''',
  '__name___service/test/support/__name___app.dart': r'''
/// The test fixture of the __name__ service.
library;

import 'package:__name___service/__name___service.dart';
import 'package:cadence/cadence.dart';
import 'package:cadence_test/cadence_test.dart';

/// Makes an `MkApp` of the service, with all parts connected.
///
/// Each test starts with one call, for example `__nameCamel__App(dependencies: __Name__Deps.fake(notes: store))`.
///
/// - [routes]: the default is all routes, `serviceRoutes`. Give fewer routes to test one route alone.
/// - [dependencies]: the default is `__Name__Deps.fake()`, with an empty store in memory for each store.
MkApp<__Name__Deps> __nameCamel__App({List<Route<Object?, __Name__Deps>>? routes, __Name__Deps? dependencies}) =>
    MkApp(routes: routes ?? serviceRoutes, dependencies: dependencies ?? __Name__Deps.fake());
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
  sdk: ^3.10.7

workspace:
  - __name___contracts
  - __name___service
''',
});
