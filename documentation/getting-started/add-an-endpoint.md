# Add an endpoint

Add `POST /notes` to the project of [the first service](first-service.md): the contract, the store, the handler, the
route and the test. Each new endpoint of a service has these parts.

| Step | File |
|---|---|
| [1. The contract](#1-the-contract) | `my_notes_contracts/lib/notes/create_note.dart`, and its export |
| [2. The store](#2-the-store) | `my_notes_service/lib/notes/note_store.dart` |
| [3. The handler](#3-the-handler) | `my_notes_service/lib/notes/create_note_handler.dart` |
| [4. The route](#4-the-route) | `my_notes_service/lib/routes.dart` |
| [5. The test and the snapshot](#5-the-test-and-the-snapshot) | `my_notes_service/test/create_note_test.dart` |

You can keep `cadence dev` open in a terminal. It reloads the app each time you save a file, and writes the errors
until all the parts are there.

## 1. The contract

The contract says what the client sends and what it gets. Make `my_notes_contracts/lib/notes/create_note.dart`:

```text
/// The incoming contract and the endpoint of `CreateNote`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'note_rules.dart';
import 'outgoing_note.dart';
```

Below the imports, add the body and the endpoint:

<!-- sample: ../samples/lib/getting_started/add_endpoint.dart#contract -->
```dart
/// The body of a request to make a note.
final class IncomingCreateNote {
  /// Makes the request.
  const IncomingCreateNote({required this.title, required this.text});

  /// The title of the note.
  final String title;

  /// The text of the note.
  final String text;

  /// The contract of the request. A request with no body gets `422`.
  static const contract = RequestContract<IncomingCreateNote>(
    name: 'IncomingCreateNote',
    read: _read,
    body: .required,
  );

  static Checked<IncomingCreateNote> _read(RequestReader r) {
    final body = r.body(const ObjectRule<IncomingCreateNote>(_readBody));
    return r.build(() => body.value);
  }

  /// Reads the fields of the body. The issue of a field has its pointer, for example `/body/title`.
  static Checked<IncomingCreateNote> _readBody(ObjectReader f) {
    final title = f.required('title', NoteRules.title);
    final text = f.required('text', NoteRules.text);
    return f.build(() => IncomingCreateNote(title: title.value, text: text.value));
  }
}

/// `POST /notes`: makes a note.
const createNote = Endpoint<IncomingCreateNote>.post(
  '/notes',
  name: 'CreateNote',
  incoming: IncomingCreateNote.contract,
  authentication: Authentication.none,
  idempotency: Idempotency.notApplicable(reason: 'a second request makes a second note'),
  description: 'Make a note.',
  responses: {
    201: ResponseSpec.of(OutgoingNote.contract, headers: {'location'}),
  },
);
```

- The rules come from `NoteRules`, so a title has the same rule in a request and in a response.
- `authentication` is `none`: each caller can make a note. See [Authentication](../guides/authentication.md).
- `idempotency` says what a second request does. Each `POST` must have it, or the app does not build. To make a second
  request safe, see [Idempotency keys](../guides/idempotency.md).

Export the file in `my_notes_contracts/lib/my_notes_contracts.dart`:

```text
export 'notes/create_note.dart';
```

This contract is written by hand, as in the starter. `dart analyze` tells you about `prefer_generated_contracts`: for
more contracts, let [the generator](../guides/generated-contracts.md) write them.

## 2. The store

In `my_notes_service/lib/notes/note_store.dart`, add the method to the interface `NoteStore`:

<!-- sample: ../samples/lib/getting_started/add_endpoint.dart#store-interface -->
```dart
/// Keeps a new note, and gives it with its new id.
///
/// If the store fails, the result is a `Fail`. This method does not throw.
Future<Checked<Note>> create({required String title, required String text});
```

Then add it to `InMemoryNoteStore`:

<!-- sample: ../samples/lib/getting_started/add_endpoint.dart#store-memory -->
```dart
@override
Future<Checked<Note>> create({required String title, required String text}) async {
  final note = Note(id: 'nte_${_notes.length + 1}', title: title, text: text);
  _notes[note.id] = note;
  return Pass(note);
}
```

A store gives a `Checked` value and does not throw. See [Checked and issues](../concepts/checked-and-issues.md).

## 3. The handler

Make `my_notes_service/lib/notes/create_note_handler.dart`:

```text
/// The handler of `CreateNote`.
library;

import 'package:cadence/cadence.dart';
import 'package:my_notes_contracts/my_notes_contracts.dart';

import '../my_notes_deps.dart';
import 'note_store.dart';
```

<!-- sample: ../samples/lib/getting_started/add_endpoint.dart#handler -->
```dart
/// Makes a note.
///
/// If the store fails, the reply has the issues of the store. Else the reply is `201` with the note and its
/// `Location`. The handler does not throw.
final class CreateNoteHandler extends ActionHandler<IncomingCreateNote> {
  /// Makes the handler with the store of the notes.
  CreateNoteHandler(this._notes);

  final NoteStore _notes;

  /// The route of `CreateNote`.
  static const route = Route<IncomingCreateNote, MyNotesDeps>.of(createNote, _create);

  static CreateNoteHandler _create(MyNotesDeps deps) => CreateNoteHandler(deps.notes);

  @override
  Future<Reply> handle(IncomingCreateNote incoming, RequestContext ctx) async => Reply.from(
    await _notes.create(title: incoming.title, text: incoming.text),
    (note) => Reply.created(
      OutgoingNote.contract.of(OutgoingNote(id: note.id, title: note.title, text: note.text)),
      location: Uri.parse('/notes/${note.id}'),
    ),
  );
}
```

The engine reads the body before it calls `handle`, so `incoming` always obeys the contract. `Reply.from` gives the
issues of a `Fail` to the client, and calls the function for a `Pass`. See [Handlers](../concepts/handlers.md).

## 4. The route

In `my_notes_service/lib/routes.dart`, import the handler and add its route:

```text
import 'notes/create_note_handler.dart';

const serviceRoutes = <Route<Object?, MyNotesDeps>>[GetNoteHandler.route, CreateNoteHandler.route];
```

Check the app in `my_notes_service`:

```sh
cadence routes
```

The list has `POST /notes`. If the app does not build, the command gives each issue at once.

## 5. The test and the snapshot

Make `my_notes_service/test/create_note_test.dart`:

```text
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'support/my_notes_app.dart';
```

<!-- sample: ../samples/test/getting_started_test.dart#test -->
```dart
void main() {
  test('201 with the note and its Location', () async {
    final response = await myNotesApp().send(
      MkRequest.post('/notes', data: {'title': 'Milk', 'text': 'Buy milk.'}),
    );
    expect(response, allOf(hasStatus(201), hasHeader('location', ['/notes/nte_1'])));
    expect(response.data, {'id': 'nte_1', 'title': 'Milk', 'text': 'Buy milk.'});
  });

  test('422 with each issue of the body', () async {
    final response = await myNotesApp().send(MkRequest.post('/notes', data: {'title': ''}));
    expect(response, hasStatus(422));
    expect(response, hasIssue(pointer: '/body/title'));
    expect(response, hasIssue(pointer: '/body/text'));
  });
}
```

Run the tests, then the check:

```sh
dart test
cadence check
```

The first run of the tests also writes the new endpoint to `test/contracts/v1.snapshot.json`. Before it, `cadence check`
tells you that the snapshot is not current. Commit the file with the change. From then on, a change that breaks the
clients of `POST /notes` fails the test. See [Contract tests and snapshots](../testing/contracts.md).

## Try it

Start `cadence dev`, and send the request in a second terminal:

```sh
curl -i -X POST http://localhost:8080/notes \
  -H 'content-type: application/json' \
  -d '{"title": "Milk", "text": "Buy milk."}'
```

```http
HTTP/1.1 201 Created
content-type: application/json
location: /notes/nte_2

{"id": "nte_2", "title": "Milk", "text": "Buy milk."}
```

Get it again with `curl http://localhost:8080/notes/nte_2`. Then send `{"title": ""}`. The response is a `422` with two
issues, one at `/body/title` and one at `/body/text`.

## What to add next

| You want | Do this |
|---|---|
| Keep the notes in a database | Start from `cadence create --db postgres` or `--db sqlite`: see [the project layout](project-layout.md#a-database-with-flyway) |
| Change or delete a resource | [Tutorial step 5](../tutorial/step-05.md): `PUT` and `DELETE` with ETags |
| Know the caller | [Tutorial step 6](../tutorial/step-06.md): authentication and permissions |
| Do slow work after the response | `cadence add job SendReminder` writes a job and its test. See [Background jobs](../guides/jobs.md) |
| Take events of a provider | `cadence add webhook stripe` writes the endpoint and its test. See [Incoming webhooks](../guides/webhooks.md) |
| Give a list one page at a time | [Pagination, filters and sorts](../guides/pagination.md) |
| Deploy the service | [Runtimes](../runtimes/README.md), then [the checklist for production](../operations/production.md) |

## Next

[The project layout](project-layout.md): each file of the project, and the commands that you use each day.
