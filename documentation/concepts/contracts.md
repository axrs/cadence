# Contracts, rules and schemas

How cadence reads a request and writes a response: a contract with a `const` rule for each field, the issues
that the rules give, and the description that clients and the OpenAPI document use.

## The idea

- A **rule** (a `Schema<T>`) reads Data and gives `Checked<T>`. `TextRule`, `Integer`, `Many`, `Choice`,
  `Timestamp` and the others are rules. A rule never throws.
- **Data** is the neutral form of a value: `null`, `bool`, `int`, `double`, `String`, bytes, a list or a map with
  text keys. A codec turns JSON, CBOR, XML or a form into Data, so the rules do not know the format.
- A **contract** is a named rule with the function that makes Data from a value: `Contract<T>`. Its name, such as
  `OutgoingNote`, is the name of the shape in the OpenAPI document.
- A **request contract**, `RequestContract<I>`, reads the path, the query, the headers, the cookies and the body of
  one request into one value `I`.
- `Incoming*` types are what clients send, and `Outgoing*` types are what the server sends. They are in the
  contracts package, and are not the types of the database.

Rules are `const`. An app declares its rules one time, and the server, the client, the OpenAPI document and the
contract snapshots all read the same values.

## An object

An `ObjectRule` reads each field with a reader `f`, and `f.build` makes the value only if each field passed:

> **Why `build` takes a function.** A read such as `f.required('text', …)` does not stop at a bad field: it records
> the issue and gives a `Field`, a box for the value. `build` calls its function only after every field passed, so
> `text.value` is safe there, and a bad request gets the issues of all its fields at once.

<!-- sample: lib/concepts/contracts.dart#incoming -->
```dart
/// The color of a note.
enum NoteColor {
  /// The default color.
  plain,

  /// A yellow note.
  yellow,

  /// A red note, for something urgent.
  red,
}

/// A new note, as a client sends it in the body of `POST /notes`.
final class IncomingNoteBody {
  /// Makes the body.
  const IncomingNoteBody({required this.text, required this.tags, required this.color, this.remindAt});

  /// The text, with no spaces at the start and the end.
  final String text;

  /// The tags, each one time.
  final List<String> tags;

  /// The color. If the client does not send it, the color is `plain`.
  final NoteColor color;

  /// When to remind the user, or `null` for no reminder.
  final DateTime? remindAt;

  /// The rule of the body. It is `const`, so the app reads it with no work at the start.
  static const schema = ObjectRule<IncomingNoteBody>(_read);

  static Checked<IncomingNoteBody> _read(ObjectReader f) {
    final text = f.required('text', const TextRule(trim: true, minLength: 1, maxLength: 280));
    final tags = f.withDefault('tags', const Many(TextRule(maxLength: 20), maxItems: 5, unique: true), <String>[]);
    final color = f.withDefault('color', const Choice(NoteColor.values), NoteColor.plain);
    final remindAt = f.optional('remindAt', const Timestamp());
    return f.build(
      () => IncomingNoteBody(text: text.value, tags: tags.value, color: color.value, remindAt: remindAt.value),
    );
  }
}
```

| Read | The key is missing | The value is `null` |
|---|---|---|
| `f.required` | `Required` | `NullNotAllowed` |
| `f.nullable` | `Required` | `null` |
| `f.optional` | `null` | `null` |
| `f.withDefault` | the default | `NullNotAllowed` |
| `f.patch` | `Patch.absent()` | `Patch.cleared()` with `clearable: true`, else `NullNotAllowed` |

`f.patch` reads a field of a JSON merge patch (RFC 7396) into a `Patch<T>`. A missing key keeps the value, `null`
clears it, and a value sets it: `patch.valueOr(current)` gives the new value, and `patch.fold` gives a result for
each change. `patch.entry(key)` gives the entry of the field in the Data of a patch.

`f.together(['amount', 'currency'])` requires a group of fields together: the object has all the keys or none of
them, and their values are all `null` or all not `null`. A partial group is one `Inconsistent` issue with the rule
`together` and the names of the group, at the first key that is missing. The OpenAPI document gives each group as
`dependentRequired`, so that the tools show it. The rule of `null` is only in the extension `x-cadence`.

The reader examines every field before `build`, so the `Fail` has the issue of each bad field. An object rule is
strict by default: a field that the rule does not read is an `UnknownField`. Give `strict: false` for the rows of a
database or the response of a different system, which can have more fields. `f.check` adds a rule that uses two
fields, for example an end that must come after a start.

## Rules

| Rule | Value | Options |
|---|---|---|
| `TextRule` | `String` | `trim`, `lowerCase`, `minLength`, `maxLength`, `pattern` with `patternName`; `TextRule.uri` |
| `Integer`, `Number`, `DecimalRule` | `int`, `double`, `DataDecimal` | `min`, `max`, `multipleOf`, `maxScale` |
| `Flag` | `bool` | |
| `Timestamp`, `DateOnly` | `DateTime`, `Date` | |
| `Uuid`, `Email` | `String` | |
| `Bytes` | `Uint8List` | `minLength`, `maxLength` |
| `Choice` | an `enum` | `wire` for other wire names |
| `Many` | `List<T>` | `minItems`, `maxItems`, `unique`, `uniqueBy`, `csv` |
| `MapOf` | `Map<String, V>` | `key`, `maxKeys` |
| `ObjectRule` | an object | `strict` |
| `Union` | one of the variants | the discriminator, `unknown`, `fallback` |
| `Nullable`, `Mapped`, `Refined`, `Lazy` | a changed rule | `null`, a conversion, a test with its issue, a rule that contains itself |
| `Described`, `DeprecatedField` | the same value | a description and examples; a field that will go |
| `PersonalField` | the same value | an analytics sink does not get the value |
| `SensitiveField` | the same value | the problem, the log and the trace do not show the value. Use it for each secret: a problem sends back the value of a field that breaks its rule ([Security](../guides/security.md#a-problem-sends-back-the-value-that-broke-a-rule)) |
| `FileUpload` | `UploadedFile` | `maxBytes`, `types`, `image` |

`Mapped` turns the value into a type of the app, for example `Mapped(TextRule(), ProductId.new)` for an extension
type of the id.

Give a `maxLength` with each `pattern`. The rule does not run the pattern on a text that is longer, and the time
of a pattern with nested quantifiers, such as `^(a+)+$`, doubles with each character of the text. `App.build` gives
a warning `cadence.inconsistent` with the rule `pattern_without_max_length` for each `TextRule` of an incoming
contract that has a `pattern` and no `maxLength`. The warning names the endpoint and the path of the field, for
example `/body/tags/item`. An outgoing contract gets no warning, because the app makes its values.

## A request

A request contract reads each part of the request with its own rule:

<!-- sample: lib/concepts/contracts.dart#request -->
```dart
/// The request `PUT /notes/:noteId?notify=true`: the id from the path, a flag from the query, and the body.
final class IncomingPutNote {
  /// Makes the request.
  const IncomingPutNote({required this.noteId, required this.notify, required this.body});

  /// The id of the note, from the path.
  final String noteId;

  /// Whether to tell the other users of the note, from the query.
  final bool notify;

  /// The new note, from the body.
  final IncomingNoteBody body;

  /// The contract of the request. It reads the path, the query and the body, and gives all their issues together.
  static const contract = RequestContract<IncomingPutNote>(
    name: 'IncomingPutNote',
    read: _read,
    body: .required,
  );

  static Checked<IncomingPutNote> _read(RequestReader r) {
    final noteId = r.path('noteId', const TextRule(maxLength: 64, pattern: r'^nte_[0-9]+$', patternName: 'note_id'));
    final notify = r.queryOr('notify', const Flag(), false);
    final body = r.body(IncomingNoteBody.schema);
    return r.build(() => IncomingPutNote(noteId: noteId.value, notify: notify.value, body: body.value));
  }
}
```

The reader examines every part before `build`. A request with a bad id, a bad flag and an empty text gets one 422
with the three issues: `/path/noteId`, `/query/notify` and `/body/text`.

`BodyRule` tells whether the request can have a body: `none` (the default: a body is an `UnknownField`),
`optional` or `required`. `r.page` and `r.filters` read the standard query of a list: see
[Pagination, filters and sorts](../guides/pagination.md).

## A PATCH request

A `PATCH` body is a JSON merge patch (RFC 7396). `Endpoint.patch` accepts `application/merge-patch+json` and
`application/json`, and another media type is `415`. Read each field with `f.patch`, which tells a missing key from
`null`, and require the fields of a group with `f.together`.

<!-- sample: lib/concepts/contracts.dart#patch -->
```dart
/// A change to a note, as a JSON merge patch: a missing key keeps the value, `null` clears it, and a value sets it.
final class IncomingNotePatch {
  /// Makes the change.
  const IncomingNotePatch({
    required this.text,
    required this.remindAt,
    required this.latitude,
    required this.longitude,
  });

  /// The new text. A note must have a text, so `null` is `NullNotAllowed`.
  final Patch<String> text;

  /// The new time of the reminder. `null` clears the reminder.
  final Patch<DateTime> remindAt;

  /// The place of the note: the latitude and the longitude come together.
  final Patch<double> latitude;

  /// The longitude of the place.
  final Patch<double> longitude;

  /// The rule of the body.
  static const schema = ObjectRule<IncomingNotePatch>(_read);

  static Checked<IncomingNotePatch> _read(ObjectReader f) {
    final text = f.patch('text', const TextRule(trim: true, minLength: 1, maxLength: 280));
    final remindAt = f.patch('remindAt', const Timestamp(), clearable: true);
    final latitude = f.patch('latitude', const Number(min: -90, max: 90), clearable: true);
    final longitude = f.patch('longitude', const Number(min: -180, max: 180), clearable: true);
    f.together(const ['latitude', 'longitude']);
    return f.build(
      () => IncomingNotePatch(
        text: text.value,
        remindAt: remindAt.value,
        latitude: latitude.value,
        longitude: longitude.value,
      ),
    );
  }

  static Checked<(String, IncomingNotePatch)> _readEndpoint(RequestReader r) {
    final id = r.path('noteId', const TextRule(minLength: 1));
    final patch = r.body(schema);
    return r.build(() => (id.value, patch.value));
  }

  /// `PATCH /notes/:noteId`. The endpoint accepts `application/merge-patch+json` and `application/json`.
  static const endpoint = Endpoint.patch(
    '/notes/:noteId',
    name: 'PatchNote',
    incoming: RequestContract(name: 'IncomingPatchNote', read: _readEndpoint, body: .required),
    authentication: .none,
    idempotency: Idempotency.notApplicable(reason: 'The same patch gives the same note each time.'),
    responses: {204: ResponseSpec.empty()},
  );
}
```

The OpenAPI document gives the two media types of the body, and each field of the patch is optional. A field that
can be cleared is nullable. The handler applies each change to the stored value with `patch.valueOr(current)`.

## Coercion by source

A JSON or CBOR body has types, so the rules are strict: `"7"` for an `Integer` is a `TypeMismatch`. The path, the
query, the headers, the cookies and a form have only text, so there the rules accept a text that is the correct
type: `"7"` is `7`, and `"true"` is `true`. The same rule works for both. In the query, a parameter that occurs two
times is a list for `Many`, and `Many(csv: true)` also splits `a,b,c` and removes the spaces at the ends of each
item. Thus a Dart client refuses to send a CSV item with a comma or a space at an end: `RequestText.query` gives an
`UnsendableText`, and the call gives an `InvalidRequestFailure`. A list in the path or a header is one text with
commas too (`RequestText.csv`). If the client cannot send it, the parameter is absent, and the call is refused.

## Nested objects and unions

A rule can hold other rules: an object in an object, a list of objects, a map of lists. The pointer of an issue in
a nested rule is put under its parent, for example `/body/items/2/sku`. The policy of the app limits the depth and
the size of the Data, so a large or deep body gives `TooDeep` or `TooLarge` and does not use the memory of the
server.

A `Union` reads one of several shapes, chosen by a field:

<!-- sample: lib/concepts/contracts.dart#union -->
```dart
/// Where a note goes after its reminder: one of two shapes, chosen by the field `type`.
sealed class IncomingAfterReminder {
  /// Makes the value.
  const IncomingAfterReminder();

  /// The rule of the value. The field `type` chooses the variant.
  static const schema = Union<IncomingAfterReminder>('type', {
    'archive': ObjectRule(_archive),
    'snooze': ObjectRule(_snooze),
  });

  static Checked<IncomingAfterReminder> _archive(ObjectReader f) => f.build(() => const ArchiveAfter());

  static Checked<IncomingAfterReminder> _snooze(ObjectReader f) {
    final minutes = f.required('minutes', const Integer(min: 5, max: 1440));
    return f.build(() => SnoozeAfter(minutes.value));
  }
}

/// Archive the note after its reminder: `{"type": "archive"}`.
final class ArchiveAfter extends IncomingAfterReminder {
  /// Makes the value.
  const ArchiveAfter();
}

/// Remind the user again after [minutes]: `{"type": "snooze", "minutes": 30}`.
final class SnoozeAfter extends IncomingAfterReminder {
  /// Makes the value.
  const SnoozeAfter(this.minutes);

  /// The minutes before the next reminder.
  final int minutes;
}
```

A known variant gives its own issues. A `type` that is not a variant gives `NotOneOf` with the allowed values.
Give `unknown` to accept a variant that a later version of the server adds.

## A response

An outgoing contract has a rule, like an incoming contract, and the function `toData`:

<!-- sample: lib/concepts/contracts.dart#outgoing -->
```dart
/// A note, as the server sends it.
final class OutgoingNote {
  /// Makes the note.
  const OutgoingNote({required this.id, required this.text, required this.tags});

  /// The id of the note.
  final String id;

  /// The text of the note.
  final String text;

  /// The tags of the note.
  final List<String> tags;

  /// The contract of the note. The engine checks each response against the rule before it sends it.
  static const contract = Contract<OutgoingNote>(name: 'OutgoingNote', schema: ObjectRule(_read), toData: _toData);

  static Checked<OutgoingNote> _read(ObjectReader f) {
    final id = f.required('id', const Described(TextRule(), 'The id of the note, for example `nte_1`.'));
    final text = f.required('text', const TextRule(minLength: 1));
    final tags = f.required('tags', const Many(TextRule()));
    return f.build(() => OutgoingNote(id: id.value, text: text.value, tags: tags.value));
  }

  static Object? _toData(OutgoingNote note) => {'id': note.id, 'text': note.text, 'tags': note.tags};
}
```

Before the engine sends a response, it makes the Data with `toData` and parses it again with the rule. If the
Data does not agree with the rule, the response is a `500` with `ContractViolation`. The issue is internal, so the
client sees only `cadence.internal`, and the log has the field that broke the contract. A server thus never sends a
response that its own clients cannot read.

## Descriptions and snapshots

`contract.describe()` gives the description of a contract: its fields, their types, their limits and the text of
`Described`. The OpenAPI document, the JSON Schema and the CDDL of an app come from these descriptions, so they
cannot differ from the code.

A contract snapshot is the description of each contract of the app, in a file. `expectContractSnapshots` from
`cadence_test` compares the contracts with the file in `test/contracts`. A change that a client can read, such as
a new optional field, writes the file again. A breaking change, such as a removed outgoing field, fails the test.

## How it fits

- [The architecture](architecture.md): the contracts package and the endpoint.
- [Checked, issues and problems](checked-and-issues.md): the issues that the rules give.
- [The request flow](request-flow.md): the node `from_content` runs the request contract.

## Where to use it

- The guide to [pagination](../guides/pagination.md) reads pages and filters with `r.page` and `r.filters`.
- The [clients](../clients/README.md) section uses the same contracts in a Dart client.
- The [testing](../testing/README.md) section has the contract snapshots.
