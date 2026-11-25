# CBOR, XML, forms and compression

Accept and send more formats than JSON: CBOR for small clients, XML for old systems, HTML forms for browsers, and
`gzip` for large responses. The handler does not change. This page describes cadence 0.1, a pre-release.

## When to use it

| Format | Use it for | Package |
|---|---|---|
| JSON | Each client. The default | `cadence` |
| CBOR | Devices and mobile apps that want small bodies, bytes and exact decimals | `cadence_cbor` |
| XML | A client that cannot read JSON | `cadence_xml` |
| A form, `application/x-www-form-urlencoded` | An HTML form with no script | `cadence` |
| `multipart/form-data` | Files; see uploads | `cadence` |

[Codecs and content negotiation](../concepts/negotiation.md) explains how the engine chooses a codec. This page
is the setup.

## Setup

Give the codecs to `App.build`, in the order of the server:

<!-- sample: ../samples/lib/guides/codecs.dart#app -->
```dart
/// Builds the app with four codecs and `gzip`.
///
/// The order of the codecs is the order of the server: with no `Accept`, or with `*/*`, the response is JSON.
Checked<SimpleApp<NotesDeps>> buildMultiFormatApp(NotesDeps root) => App.build(
  routes: codecRoutes,
  root: root,
  work: const UnitOfWork.none(reason: 'the notes are in memory'),
  codecs: codecRegistry,
  interceptors: [compression],
);

/// The codecs: JSON first, then CBOR and XML, and forms for the request bodies only.
final codecRegistry = CodecRegistry(const [
  JsonCodec(),
  CborCodec(),
  XmlCodec(),
  FormCodec(),
], fallback: const JsonCodec());

/// Compresses a response of 1024 bytes or more with `gzip`, if the client accepts it.
const compression = CompressionInterceptor<NotesDeps>([Compressor('gzip', _gzip)]);

List<int> _gzip(List<int> bytes) => gzip.encode(bytes);
```

A contract reads data, not bytes, so the same contract reads JSON, CBOR, XML and a form. An endpoint can limit the
formats of its request body with `consumes`:

<!-- sample: ../samples/lib/guides/codecs.dart#endpoint -->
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

## How each codec reads and writes

| Codec | Request body | Response | Problem | Types |
|---|---|---|---|---|
| `JsonCodec` | `application/json`, `*+json` | `application/json` | `application/problem+json` | Strict |
| `CborCodec` | `application/cbor` | `application/cbor` | `application/problem+cbor` | Strict. Timestamps, bytes and decimals keep their type |
| `XmlCodec` | `application/xml` | `application/xml`, root `<data>` | `application/problem+xml` (RFC 9457) | Texts only. A rule changes `"12"` to `12` |
| `FormCodec` | `application/x-www-form-urlencoded` | — | — | Texts only, as the query |

In XML, a map gives one element for each key, a list gives one `<i>` element for each item, and `null` gives
`xsi:nil="true"`. A key that is not an XML name, that starts with `xml`, or that is `i` gives `<entry key="…">`,
and the codec reads it back. XML 1.0 cannot hold a control character other than a tab or a line break, so the codec
writes U+FFFD in its place: the XML text of such a value is not the same as the stored value. A CBOR problem has the
same members as a JSON problem, so a client can compare them.

## Compression

`CompressionInterceptor` compresses a response if the client accepts the coding, the body is 1024 bytes or more,
and the content type is text, JSON, XML or CBOR. It does not compress a stream. Each response gets
`Vary: Accept-Encoding`, and a compressed response with a strong `ETag` gets a tag with the coding, for example
`"v1-gzip"`. The engine accepts that tag in a precondition.
Give the compressors in your order of choice, for example Brotli first and `gzip` second.

## Options

| Option | Default | What it does |
|---|---|---|
| `CodecRegistry(codecs, fallback:)` | JSON only | The codecs, and the codec of a response when no codec agrees with `Accept` |
| `SystemPolicy(strictAccept: true)` | `false` | 406 instead of the fallback codec |
| `Endpoint.consumes` | Each codec | The media types of the request body of one endpoint |
| `CborCodec(problemType:)` | `application/problem+cbor` | Give `application/cbor` if a client must see one media type |
| `CompressionInterceptor(minimumBytes:, compressible:)` | 1024, textual types | When to compress |

## Issues and statuses

| Issue | Status | When |
|---|---|---|
| `cadence.unsupported_media_type` | 415 | No codec, or not `consumes`, accepts the `Content-Type` |
| `cadence.malformed` | 400 | The codec cannot decode the bytes, or the arrays, objects or elements of the body are deeper than 512 levels (`JsonCodec.maxDepth`, `CborCodec.maxDepth`, `XmlCodec.maxDepth`). The depth limit of the app, `RequestLimits.depth` (32), then gives `cadence.too_deep` for a smaller depth |
| `cadence.too_large` | 422 | The body has more values than `maxNodes` of the codec, 100,000 by default. Each array, object, key and scalar counts (each element for XML, each field for a form). The codec counts before it builds the Data, so a small body of many empty values cannot use much memory. For a larger limit, give the codec to the app with your own value, for example `JsonCodec(maxNodes: 500000)` |
| `cadence.too_large` | 422 | An object or a map of the body has more keys than `maxKeysPerObject` of the codec, 256 by default, the same as `RequestLimits.keysPerObject`. For a form, the different names count. The issue has no pointer. The codec counts the keys before it builds a map, because the hash of a text has no seed in the Dart VM: a client can send many keys with one hash code, and a large map of them is slow. If you make `keysPerObject` larger, give each codec the same limit, for example `JsonCodec(maxKeysPerObject: 1000)`. A large limit lets such a body cost more time again |
| `cadence.not_acceptable` | 406 | With `strictAccept`, no codec agrees with `Accept` |

## Tests

`MkRequest` has `.accept`, `.contentType` and `.raw(bytes)`. `MkResponse.data` decodes the body with the codec of
its content type, so the same `hasData` checks each format:

<!-- sample: ../samples/test/codecs_test.dart#test -->
```dart
void main() {
  late MkApp<NotesDeps> app;

  setUp(() {
    app = MkApp<NotesDeps>(
      routes: codecRoutes,
      dependencies: (notes: NoteStore({'nte_1': const Note('Buy milk'), 'nte_2': Note('x' * 2000)})),
      work: const UnitOfWork.none(reason: 'the notes are in memory'),
      codecs: codecRegistry,
      interceptors: [compression],
    );
  });

  test('Accept chooses the format of the response, and the data stays the same', () async {
    final cbor = await app.send(MkRequest.get('/notes/nte_1').accept('application/cbor'));
    expect(cbor, allOf(hasHeader('content-type', ['application/cbor']), hasData({'text': 'Buy milk'})));
    final xml = await app.send(MkRequest.get('/notes/nte_1').accept('application/xml'));
    expect(utf8.decode(xml.bytes), contains('<text>Buy milk</text>'));
  });

  test('an HTML form is a body too, and a media type that the endpoint does not consume gets 415', () async {
    final form = MkRequest.post(
      '/notes',
    ).contentType('application/x-www-form-urlencoded').raw(utf8.encode('text=Buy+bread'));
    expect(await app.send(form), hasData({'text': 'Buy bread'}));
    final xml = MkRequest.post('/notes').contentType('application/xml').raw(utf8.encode('<data/>'));
    expect(await app.send(xml), hasProblem(status: 415));
  });

  test('a large response is compressed if the client accepts gzip', () async {
    final res = await app.send(MkRequest.get('/notes/nte_2').header('accept-encoding', 'gzip'));
    expect(res.response.body.contentEncoding, 'gzip');
    expect(res, hasHeader('vary', contains('Accept-Encoding')));
  });
}
```

## Limits

- `XmlCodec` has no schema of its own and no attributes: each value is an element.
- `FormCodec` reads flat fields: a name that occurs more than one time gives a list. Use JSON for nested data.

