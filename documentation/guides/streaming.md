# Streamed responses and exports

Send a read that is too large for one page as a stream of items, and move a longer read to an export job. A
browser can read the same stream as Server-Sent Events.

For a complete service that you can run, see the recipe
[A scheduled export to download](../cookbook/scheduled-export.md).

## When to use it

| The read | Use |
|---|---|
| One screen of items | [Pagination](pagination.md) |
| All the items, in about one minute or less: a sync of a mobile app, a CSV of one day | A streamed response |
| Longer, or a file that the user downloads later | An export job that writes a file |
| A file or a report of known size that a client downloads, and can continue | A [download](#downloads-and-ranges): a `RawPayload` with a strong `ETag` |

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
  authentication: .none,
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
| Server-Sent Events | `text/event-stream` | One event: a `data:` line with the JSON of the item | The event `error`, with the problem |

The JSON codec gives NDJSON and the CBOR codec gives a CBOR sequence, so the formats follow the codecs of the app.
In CSV, the keys of the first item are the columns, and a nested value goes in its cell as JSON. A text cell that
starts with `=`, `+`, `-`, `@`, a tab or a carriage return gets a `'` before it. A spreadsheet program then shows the
text and does not run it as a formula (CSV injection). A number keeps its sign.

## Server-Sent Events

A browser reads a stream with `EventSource`, which sends `Accept: text/event-stream`. The same endpoint and the same
handler give the events: you do not declare a different response.

To give an event an id, a name or a retry time, make the item class implement `SseEvent` of `cadence_contract`. The
contracts package can declare it, because `SseEvent` has no dependency on the server:

<!-- sample: ../samples/lib/guides/server_sent_events.dart#event -->
```dart
/// A change of a note. As an item of a stream, it is one event with an id and a name.
final class NoteChanged implements SseEvent {
  /// Makes the change [eventId] of the note with the [text].
  const NoteChanged(this.eventId, this.text);

  /// The id of the change, for example `chg_7`. A browser sends the last id when it connects again.
  @override
  final String eventId;

  /// The text of the note after the change.
  final String text;

  /// The name of the event: a browser reads it with `addEventListener('note', …)`.
  @override
  String get eventType => 'note';

  /// The browser waits for its default time before it connects again.
  @override
  Duration? get retry => null;

  /// The contract of a change. The `data:` line of the event is this JSON.
  static const contract = Contract<NoteChanged>(name: 'NoteChanged', schema: ObjectRule(_read), toData: _toData);

  static Checked<NoteChanged> _read(ObjectReader f) {
    final id = f.required('id', const TextRule());
    final text = f.required('text', const TextRule());
    return f.build(() => NoteChanged(id.value, text.value));
  }

  static Object? _toData(NoteChanged change) => {'id': change.eventId, 'text': change.text};
}
```

The event of a change is:

```text
id: chg_1
event: note
data: {"id":"chg_1","text":"Buy milk"}

```

An item that does not implement `SseEvent` gives only its `data:` line. A browser gives it to `onmessage`.

When the connection breaks, a browser connects again and sends the id of the last event that it read in
`Last-Event-ID`. Read it with `ctx.lastEventId`, and continue after that event:

<!-- sample: ../samples/lib/guides/server_sent_events.dart#handler -->
```dart
/// Gives the changes after the last event that the browser read.
final class NoteChangesHandler extends ActionHandler<void> {
  /// Makes the handler.
  const NoteChangesHandler(this.feed);

  /// The store.
  final ChangeFeed feed;

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async => Reply.ok(
    // `ctx.lastEventId` is the header `Last-Event-ID`, or `null` on the first connection.
    StreamedPayload(NoteChanged.contract, feed.after(ctx.lastEventId), heartbeat: const Duration(seconds: 30)),
  );
}
```

Each `heartbeat` (15 seconds by default) with no item, the server sends an empty comment line `:`. A proxy then
does not close a quiet connection, and a browser does not give the comment to the page. `Duration.zero` sends no
heartbeat. The other formats have no comments, so they ignore `heartbeat`. The `write` timeout of the server
still applies to each event.

In a browser:

```js
const changes = new EventSource('/notes:changes');
changes.addEventListener('note', (e) => show(JSON.parse(e.data)));
changes.addEventListener('error', (e) => {
  // A problem from the server has data. A broken connection has none, and the browser connects again.
  if (e.data) { changes.close(); report(JSON.parse(e.data)); }
});
```

`EventSource` sends no `Authorization` header. Use a cookie on the same site, or an endpoint with
`authentication: .none` that gives only public data.

When a stream ends, a browser connects again after its retry time, and sends `Last-Event-ID`. Give each event an
id, and continue after it as above: the next stream then gives only the new events. For a stream that ends, close
the `EventSource` in the page after the last event.

A page on another origin needs CORS: put the origin of the page in `Cors.allow` of the `SecurityPolicy`. A page
must not come from a response of the API itself: the strict `Content-Security-Policy` of cadence
(`default-src 'none'`) stops each request of that page.

## Errors in the middle

The status and the headers go to the client with the first byte. If the store fails after that, the status stays
200, and the stream ends with a problem item. A client must read the last item to know that the stream is
complete.

## Downloads and ranges

A download is a `RawPayload`: exact bytes with their content type. If the reply has a strong `ETag` and the body has
a length, the engine answers `Range` for it. A client can then continue a download that stopped, or read one part
of a large file. Declare `206` and `416` in the responses of the endpoint:

<!-- sample: ../samples/lib/guides/downloads.dart#endpoint -->
```dart
/// `GET /reports/:id`: the CSV of a report. A client can ask for a range, for example to continue a download.
const getReport = Endpoint<String>.get(
  '/reports/:id',
  name: 'GetReport',
  incoming: RequestContract(name: 'IncomingGetReport', read: _readId),
  authentication: .none,
  issues: {NotFound.info},
  responses: {200: ResponseSpec.empty(), 206: ResponseSpec.empty(), 416: ResponseSpec.empty()},
);
```

A body of bytes needs nothing more. The engine sends the bytes of the range:

<!-- sample: ../samples/lib/guides/downloads.dart#bytes -->
```dart
/// Gives the CSV of a report as bytes. The version of the report is its strong `ETag`, so the engine answers a
/// range.
final class GetReportHandler extends ActionHandler<String> {
  /// Makes the handler with the [reports], by id.
  const GetReportHandler(this.reports);

  /// The text and the version of each report.
  final Map<String, ({String csv, int version})> reports;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    final report = reports[incoming];
    if (report == null) return Reply.fail(NotFound('report', id: incoming));
    return Reply.ok(
      RawPayload(EncodedBody.bytes(utf8.encode(report.csv), contentType: 'text/csv; charset=utf-8')),
      headers: Headers.of({'etag': '"$incoming-${report.version}"'}),
    );
  }
}
```

A stream needs its length. The engine then skips the bytes before the range. If the source can read one part,
give `readRange`, and the engine reads only the bytes of the range. `StaticFiles` does the same with its
`FileSource`:

<!-- sample: ../samples/lib/guides/downloads.dart#reader -->
```dart
/// Gives a large file of a [FileSource] as a stream. The function `readRange` reads only the bytes of a range.
Future<Reply> sendFile(FileSource files, String path) async {
  switch (await files.stat(path)) {
    case Fail(:final issues):
      return Reply.reject(issues);
    case Pass(value: null):
      return Reply.fail(NotFound('file', id: path));
    case Pass(value: final info?):
      return switch (await files.read(path)) {
        Fail(:final issues) => Reply.reject(issues),
        Pass(value: final stream) => Reply.ok(
          RawPayload(
            EncodedBody.stream(stream, contentType: 'application/octet-stream', length: info.size),
            readRange: (range) => files.read(path, range: range),
          ),
          headers: Headers.of({'etag': info.etag, 'last-modified': formatHttpDate(info.modified)}),
        ),
      };
  }
}
```

| Request | Response |
|---|---|
| A `GET` with no `Range` | `200` with the whole body and `Accept-Ranges: bytes` |
| `Range: bytes=0-499`, `bytes=500-` or `bytes=-500` | `206` with the bytes of the range and `Content-Range: bytes <start>-<end>/<size>` |
| A range that starts after the end of the body | `416` with `Content-Range: bytes */<size>` and no body |
| `If-Range` with a different tag, a weak tag, or a different date than `Last-Modified` | `200` with the whole body |
| A list of ranges, for example `bytes=0-1,4-5` | `206` with `multipart/byteranges`: one part for each range, each with the `Content-Type` of the body and its `Content-Range` |
| A list in which no range is in the body | `416` with `Content-Range: bytes */<size>` |
| More than 16 ranges, or more than 2 ranges that overlap a range before them or start before it | `200` with the whole body |
| A list of ranges of a body with a `Content-Encoding` | `200` with the whole body. One range gives `206` |
| A `Range` that is not correct | `200` with the whole body |
| `HEAD` | `200` with `Accept-Ranges: bytes` and the length, and no range |

The conditional requests come first: a `ResourceHandler` gives `304` or `412` before the engine looks at `Range`.
The engine records the note `range` in the trace, for example `bytes 0-499/2000` or `bytes 0-1,4-5/2000`.

For a list, the engine ignores a range that starts after the body, merges the ranges that overlap or touch, and
sorts the parts by their start (RFC 9110, sections 14.2 and 14.6). If one range is left, the response is a plain
`206` with `Content-Range`. The `Content-Length` of a multipart body is exact. The boundary comes from the `ETag`
and the ranges, so the same request gives the same bytes. A body of bytes gives each part from memory. A stream
with a `readRange` gets one call for each part. A stream with no `readRange` is read one time, and the engine
skips the bytes between the parts.

| The reply | Ranges |
|---|---|
| `RawPayload` with a strong `ETag` and a length | Yes |
| `RawPayload(body, ranges: false)` | No, and no `Accept-Ranges` |
| A weak `ETag`, no `ETag`, or a stream with no length | No |
| The header `Accept-Ranges: none` of the handler | No |
| A `Contracted` payload, `Rendered` or `StreamedPayload` | No: the codec chooses the bytes, so a tag does not name them |
| A body that a `CompressionInterceptor` compresses | No. The interceptor does not compress a `206`, and removes `Accept-Ranges` |

## Options

| Rule | What happens |
|---|---|
| The method | `App.build` fails for a stream on a route that is not `GET` (`stream_needs_get`) |
| The unit of work | It must be read-only (`stream_needs_read_only`). It stays open while the client reads, and ends with the stream. If an interceptor replaces the body, or the response becomes a `500`, the work rolls back at once |
| Effects | A handler of a stream must not record an effect. The engine gives 500 before the first byte |
| Each item | The engine checks it against the item contract, as for each response |

## Runtimes

| Runtime | Behaviour |
|---|---|
| shelf, relic, dart_frog and `cadence_server` | Chunked transfer: a true stream |
| AWS Lambda with response streaming | A true stream, up to the limit of Lambda |
| AWS Lambda, buffered | The adapter keeps the whole body. Over the payload limit, the response is 413 `cadence.response_too_large` before any byte |

Server-Sent Events need a true stream: use shelf, `cadence_server`, relic or dart_frog. A buffered Lambda sends
the events only when the stream ends.

## Issues and statuses

| Issue | Status | When |
|---|---|---|
| The issue of the `Fail` item | 200, then a problem item | The store failed in the middle of the stream |
| `cadence.response_too_large` | 413 | A buffered runtime cannot send so large a response |
| None | 206 | A [download](#downloads-and-ranges) gives one range, or the parts of a list of ranges |
| None | 416 | The range of a download starts after the end of the body |
| The issue of `readRange` | Its status | The source of a download failed to read the range |

## Tests

`MkResponse.items(contract)` reads the items of an NDJSON response, and `hasStreamProblem` checks the last problem
item of NDJSON or CSV:

<!-- sample: ../samples/test/streaming_test.dart#test -->
```dart
void main() {
  MkApp<NoteFeed> appOf(NoteFeed feed) => MkApp(
    routes: streamRoutes,
    deps: feed,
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

`MkResponse.events` reads the events of a `text/event-stream` response, with the id, the name and the JSON data of
each event:

<!-- sample: ../samples/test/server_sent_events_test.dart#test -->
```dart
void main() {
  MkApp<ChangeFeed> appOf(ChangeFeed feed) => MkApp(
    routes: changeRoutes,
    deps: feed,
    work: const UnitOfWork.none(reason: 'the changes are in memory'),
  );

  const changes = [NoteChanged('chg_1', 'Buy milk'), NoteChanged('chg_2', 'Call Bo'), NoteChanged('chg_3', 'Pay rent')];

  test('Accept: text/event-stream gives one event for each change', () async {
    final res = await appOf(
      const FakeChangeFeed(changes),
    ).send(MkRequest.get('/notes:changes').accept('text/event-stream'));
    expect(res, hasHeader('content-type', ['text/event-stream']));
    final events = res.events.valueOrNull ?? const [];
    expect(
      [for (final event in events) (event.id, event.event)],
      [
        ('chg_1', 'note'),
        ('chg_2', 'note'),
        ('chg_3', 'note'),
      ],
    );
    expect(events.first.data, {'id': 'chg_1', 'text': 'Buy milk'});
  });

  test('Last-Event-ID continues after the last event that the browser read', () async {
    final request = MkRequest.get('/notes:changes').accept('text/event-stream').header('last-event-id', 'chg_1');
    final res = await appOf(const FakeChangeFeed(changes)).send(request);
    expect([for (final event in res.events.valueOrNull ?? const <MkServerEvent>[]) event.id], ['chg_2', 'chg_3']);
  });

  test('a store that fails in the middle ends the stream with the event error', () async {
    final res = await appOf(
      const FakeChangeFeed(changes, failAfter: 1),
    ).send(MkRequest.get('/notes:changes').accept('text/event-stream'));
    final events = res.events.valueOrNull ?? const [];
    expect([for (final event in events) event.event], ['note', 'error']);
    expect(res, hasStreamProblem(code: 'cadence.unavailable', status: 503));
  });
}
```

A test of a download sends `Range` with `MkRequest.header`:

<!-- sample: ../samples/test/downloads_test.dart#test -->
```dart
final app = MkApp<String>(
  routes: reportRoutes<String>({'rpt_1': (csv: 'day,total\r\n2026-12-01,42\r\n', version: 3)}),
  deps: 'no dependencies',
  work: const UnitOfWork.none(reason: 'the reports are in memory'),
);

test('a range gives 206 with Content-Range', () async {
  final part = await app.send(MkRequest.get('/reports/rpt_1').header('range', 'bytes=0-8'));
  expect((part.status, part.headers['content-range']), (206, 'bytes 0-8/26'));
  expect(utf8.decode(part.bytes), 'day,total');
});

test('an old If-Range gives the whole report', () async {
  final request = MkRequest.get('/reports/rpt_1').header('range', 'bytes=0-8').header('if-range', '"rpt_1-2"');
  final whole = await app.send(request);
  expect((whole.status, whole.bytes.length), (200, 26));
});

test('two ranges give the parts of multipart/byteranges', () async {
  final parts = await app.send(MkRequest.get('/reports/rpt_1').header('range', 'bytes=0-2,-4'));
  expect(parts.status, 206);
  expect(parts.response.body.contentType, startsWith('multipart/byteranges; boundary='));
  expect(
    utf8.decode(parts.bytes),
    allOf(contains('Content-Range: bytes 0-2/26'), contains('Content-Range: bytes 22-25/26')),
  );
});

test('a range after the end gives 416', () async {
  final out = await app.send(MkRequest.get('/reports/rpt_1').header('range', 'bytes=99-'));
  expect((out.status, out.headers['content-range']), (416, 'bytes */26'));
});
```

## Limits

- A stream has no `ETag` and no `Content-Length`, because the headers go before the items. Thus it has no range.
- A list of ranges has 16 ranges at most. A body with a `Content-Encoding` gets one range only.
- No setting ends a long stream after a time and gives a cursor to continue. For that, give the list as
  [pages](pagination.md).
- `MkResponse` does not read a CBOR sequence.
- The server does not choose a `retry:` time. An item gives it with `SseEvent.retry`.
