# Streamed responses and exports

Send a read that is too large for one page as a stream of items, and move a longer read to an export job. This
page describes cadence 0.1, a pre-release.

## When to use it

| The read | Use |
|---|---|
| One screen of items | [Pagination](pagination.md) |
| All the items, in about one minute or less: a sync of a mobile app, a CSV of one day | A streamed response |
| Longer, or a file that the user downloads later | An export job that writes a file |

A stream sends each item when the store gives it. The server does not keep all the items in memory, and a slow
client slows the store instead of filling the memory.

## Setup

Declare the response as a stream of an item contract. A stream must be a `GET`:

<!-- sample: ../samples/lib/guides/streaming.dart#endpoint -->
```dart
/// `GET /notes:export`: each note, as a stream. The client chooses NDJSON or CSV with `Accept`.
const exportNotes = Endpoint<void>.get(
  '/notes:export',
  name: 'ExportNotes',
  incoming: RequestContract(name: 'IncomingExportNotes', read: _readNothing),
  authentication: Authentication.none,
  responses: {200: ResponseSpec.stream(Note.contract)},
);
```

The handler gives a `StreamedPayload` of a `Stream<Checked<T>>`. Use `StreamedPayload.values` for a
`Stream<T>` whose items are all correct:

<!-- sample: ../samples/lib/guides/streaming.dart#handler -->
```dart
/// Gives the notes as a stream. The engine pulls each item when the client can take it, and checks each item
/// against the contract.
final class ExportNotesHandler extends ActionHandler<void> {
  /// Makes the handler.
  const ExportNotesHandler(this.feed);

  /// The store.
  final NoteFeed feed;

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async => Reply.ok(StreamedPayload(Note.contract, feed.all()));
}
```

## Formats

The client chooses the format with `Accept`, as for any response:

| Format | Media type | Each item | An error in the middle |
|---|---|---|---|
| NDJSON, the default | `application/x-ndjson` | One JSON value on each line | A last line `{"$problem": {…}}` |
| CBOR sequence | `application/cbor-seq` | One CBOR item after the other | A last map `{"$problem": {…}}` |
| CSV | `text/csv` | A header row, then one row for each item | A last row `#error,<code>,<requestId>` |

The JSON codec gives NDJSON and the CBOR codec gives a CBOR sequence, so the formats follow the codecs of the app.
In CSV, the keys of the first item are the columns, and a nested value goes in its cell as JSON.

## Errors in the middle

The status and the headers go to the client with the first byte. If the store fails after that, the status stays
200, and the stream ends with a problem item. A client must read the last item to know that the stream is
complete.

## Options

| Rule | What happens |
|---|---|
| The method | `App.build` fails for a stream on a route that is not `GET` (`stream_needs_get`) |
| The unit of work | It must be read-only (`stream_needs_read_only`). It stays open while the client reads, and ends with the stream |
| Effects | A handler of a stream must not record an effect. The engine gives 500 before the first byte |
| Each item | The engine checks it against the item contract, as for each response |

## Runtimes

| Runtime | Behaviour |
|---|---|
| shelf and dart_frog | Chunked transfer: a true stream |
| AWS Lambda with response streaming | A true stream, up to the limit of Lambda |
| AWS Lambda, buffered | The adapter keeps the whole body. Over the payload limit, the response is 413 `cadence.response_too_large` before any byte |

## Issues and statuses

| Issue | Status | When |
|---|---|---|
| The issue of the `Fail` item | 200, then a problem item | The store failed in the middle of the stream |
| `cadence.response_too_large` | 413 | A buffered runtime cannot send so large a response |

## Tests

`MkResponse.items(contract)` reads the items of an NDJSON response, and `hasStreamProblem` checks the last problem
item of NDJSON or CSV:

<!-- sample: ../samples/test/streaming_test.dart#test -->
```dart
void main() {
  MkApp<NoteFeed> appOf(NoteFeed feed) => MkApp(
    routes: streamRoutes,
    dependencies: feed,
    work: const UnitOfWork.none(reason: 'the notes are in memory'),
  );

  const notes = [Note('Buy milk'), Note('Call Bo'), Note('Pay rent')];

  test('the default is NDJSON: one JSON value for each line', () async {
    final res = await appOf(FakeNoteFeed(notes)).send(MkRequest.get('/notes:export'));
    expect(res.items(Note.contract).valueOrNull?.map((note) => note.text), ['Buy milk', 'Call Bo', 'Pay rent']);
  });

  test('Accept: text/csv gives a header row and one row for each note', () async {
    final res = await appOf(FakeNoteFeed(notes)).send(MkRequest.get('/notes:export').accept('text/csv'));
    expect(utf8.decode(res.bytes), 'text\r\nBuy milk\r\nCall Bo\r\nPay rent\r\n');
  });

  test('a store that fails in the middle ends the stream with a problem item', () async {
    final res = await appOf(FakeNoteFeed(notes, failAfter: 2)).send(MkRequest.get('/notes:export'));
    expect(res, hasStatus(200));
    expect(res, hasStreamProblem(code: 'cadence.unavailable', status: 503));
  });
}
```

## Limits

- A stream has no `ETag` and no `Content-Length`, because the headers go before the items.
- A deadline that ends a long stream with a cursor to continue (`StreamPolicy.maxDuration`) is planned, not built.
- `MkResponse` does not read a CBOR sequence yet.

