# Example

An endpoint that each codec serves. The endpoint declares no media type:

<!-- sample: ../../../documentation/samples/lib/guides/codecs.dart#endpoint -->
```dart
/// `POST /notes`, for a JSON body, a CBOR body or an HTML form. Another media type gets `415`.
const addNoteFromForm = Endpoint<IncomingAddNote>.post(
  '/notes',
  name: 'AddNote',
  incoming: IncomingAddNote.contract,
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'a second note is harmless'),
  consumes: {'application/json', 'application/cbor', 'application/x-www-form-urlencoded'},
  responses: {200: ResponseSpec.of(Note.contract)},
);
```

The samples package of the documentation runs this code. See [Codecs and
compression](../../../documentation/guides/codecs.md).
