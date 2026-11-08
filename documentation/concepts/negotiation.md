# Codecs and content negotiation

How cadence reads and writes bodies in more than one format: a handler gives a neutral payload, a codec turns it
into bytes, and the request headers choose the codec, the language and the compression. This page describes
cadence 0.1, a pre-release.

## The idea

- A **payload** is what a handler gives in a `Reply`: a value with its contract, not bytes. The handler does not
  know the format of the response.
- A **codec** turns bytes into Data for a request, and Data into bytes for a response. JSON and forms are in
  `cadence`; CBOR and XML are in `cadence_cbor` and `cadence_xml`.
- **Content negotiation** chooses the codec of a response from `Accept`, the messages from `Accept-Language`, and
  the compression from `Accept-Encoding`.

Because the contract reads Data and not JSON, one endpoint accepts JSON, CBOR, XML or a form with no change to its
handler.

## Payloads

| Payload | Made by | What the engine does |
|---|---|---|
| `Contracted` | `contract.of(value)` | Checks the Data against the contract, then encodes it with the negotiated codec |
| `Paged` | `Reply.page` | The same, for a page of a list, with the cursors signed |
| `StreamedPayload` | A stream of items | Encodes each item, for example as NDJSON |
| `Rendered` | The app | Calls the renderer of the accepted media type; no codec |
| `RawPayload` | The app | Sends the bytes as they are |
| `EmptyPayload` | `Payload.empty` | Sends no body |

A `Rendered` payload is for a form that is not Data, such as HTML, CSV or an image:

<!-- sample: lib/concepts/negotiation.dart#rendered -->
```dart
/// Gives the [note] as plain text or as HTML. The engine calls only the renderer of the media type that the client
/// accepts.
Reply noteAsText(Note note) => Reply.ok(
  Rendered({
    const MediaType('text', 'plain'): () => Pass(EncodedBody.bytes(utf8.encode(note.text))),
    const MediaType('text', 'html'): () =>
        Pass(EncodedBody.bytes(utf8.encode('<p>${htmlEscape.convert(note.text)}</p>'))),
  }),
);
```

## Codecs

| Codec | Package | Requests | Responses | Problems |
|---|---|---|---|---|
| `JsonCodec` | `cadence` | `application/json`, `*+json` | `application/json` | `application/problem+json` |
| `FormCodec` | `cadence` | `application/x-www-form-urlencoded` | — | — |
| `MultipartCodec` | `cadence` | `multipart/form-data` | — | — |
| `CborCodec` | `cadence_cbor` | `application/cbor` | `application/cbor` | `application/problem+cbor` |
| `XmlCodec` | `cadence_xml` | `application/xml` | `application/xml` | `application/problem+xml` |

A form gives only text, so the engine reads a form body with the coercion of the query: `"12"` can be a number.
JSON and CBOR are strict. See [Contracts, rules and schemas](contracts.md#coercion-by-source).

For a request, the `Content-Type` chooses the codec. A media type that no codec accepts gives 415. Bytes that the
codec cannot decode give 400 with `Malformed`. An endpoint can limit its media types with `consumes`.

## The response

For a response, the engine compares `Accept` with the codecs: the highest quality wins, then the most specific
media type, then the order of the codecs. With no `Accept`, or `*/*`, the first codec wins. A problem uses the
problem media type of the same codec. The response has `Vary: Accept`.

If no codec agrees with `Accept`, the engine uses the fallback codec. With `SystemPolicy(strictAccept: true)` the
response is a 406 instead, with the media types that the app has. The 406 itself uses the fallback codec.
An endpoint whose success responses have no contract, other than a `204`, replies with a `Rendered` or a
`RawPayload`. For it, the handler runs first, and the 406 lists the media types of its renderers.

<!-- sample: lib/concepts/negotiation.dart#app -->
```dart
/// Builds the app of the notes with these settings:
///
/// - JSON for the responses, and JSON or a form for the request bodies.
/// - A `406` if the client accepts no media type of the app.
/// - English messages by default, and German messages for `Accept-Language: de`.
/// - `gzip` for a body of 1024 bytes or more, if the client accepts it.
Checked<SimpleApp<NotesDeps>> buildNegotiatedNotesApp(NotesDeps root) => App.build(
  routes: [Route.of(getNote, (deps) => GetNoteHandler(deps.notes))],
  root: root,
  work: const UnitOfWork.none(reason: 'the notes are in memory'),
  codecs: CodecRegistry(const [JsonCodec(), FormCodec()], fallback: const JsonCodec()),
  system: const SystemPolicy(strictAccept: true),
  languages: const Languages(others: {'de': GermanMessages()}),
  interceptors: const [
    CompressionInterceptor([Compressor('gzip', _gzip)]),
  ],
);

List<int> _gzip(List<int> bytes) => gzip.encode(bytes);
```

## Languages

The messages of the issues and the title of a problem come from an `IssueMessages`. `EnglishIssueMessages` is the
default, and covers each kind of cadence. An app gives other languages in the `others` map of `App.build(languages: Languages(...))`:

<!-- sample: lib/concepts/negotiation.dart#messages -->
```dart
/// The German messages. A real app gives a message for each kind; the other kinds keep the English message.
final class GermanMessages extends EnglishIssueMessages {
  /// Makes the messages.
  const GermanMessages();

  @override
  String title(int status) => switch (status) {
    404 => 'Die Ressource wurde nicht gefunden',
    _ => super.title(status),
  };

  @override
  String message(Issue issue) => switch (issue.kind) {
    NotFound() => 'Die Notiz existiert nicht',
    _ => super.message(issue),
  };
}
```

With `Accept-Language: de`, a 404 has the German title and message, and `Content-Language: de`. With more than one
language, each response has `Vary: Accept-Language`. The code, the pointer and the params of an issue do not change
with the language: a client reads those, and a person reads the message. A language never gives 406.

To keep the text of each message in translation files, with no Dart code for each kind, see
[The messages of the problems](../guides/messages.md).

## Compression

`CompressionInterceptor` compresses a response for `Accept-Encoding`. The core has no `dart:io`, so the app gives
the function of each coding, such as `gzip.encode`. The interceptor compresses only:

- a body of bytes with `minimumBytes` or more (1024 by default), not a stream;
- a content type that it can compress: text, JSON, XML and CBOR by default;
- a response that has no `Content-Encoding` yet.

Each response gets `Vary: Accept-Encoding`. A compressed response is another representation, so a strong `ETag`
gets the coding, for example `"v1-gzip"` for `"v1"`. The engine accepts that tag in `If-Match` and `If-None-Match`,
so a client of a compressed body can still update the resource. A coding that is not a standard HTTP coding gives a
weak `ETag`.

A range with a structured suffix, for example `application/vnd.shop.v2+json`, chooses the codec of the suffix when no
codec has that exact type. Thus `VersionSource.vendorMediaType` also works with `SystemPolicy(strictAccept: true)`.
The response has the media type of the codec.

## How it fits

- [The request flow](request-flow.md): the nodes `is_content_type_accepted`, `has_accept`, `accept_matches`,
  `has_accept_language` and `has_accept_encoding`.
- [Contracts, rules and schemas](contracts.md): the rules that read the Data of each codec.
- [Endpoints, routes and handlers](handlers.md): the replies that carry a payload.

## Where to use it

- The [guides](../guides/README.md) set up CBOR, XML, forms and compression.
- The [clients](../clients/README.md) section reads a problem in each format.

