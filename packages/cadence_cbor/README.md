# cadence_cbor

The CBOR codec for cadence (RFC 8949). A client that sends `Accept: application/cbor` gets the same data as a JSON
client, in fewer bytes. This package is part of cadence 0.1, a pre-release.

## What it does

- **`CborCodec`.** Reads and writes the bodies of requests and responses as CBOR, and the problems as
  `application/problem+cbor`.
- **Each Data value.** Bytes, timestamps, big integers and decimals have their own CBOR forms. A JSON body has
  them as texts.
- **Sequences.** A stream of items is a CBOR sequence (RFC 8742).

## Install

The package is not on pub.dev yet. Until it is, use a path dependency to a checkout of the cadence repository
(see [Installation](../../documentation/getting-started/installation.md)):

```yaml
dependencies:
  cadence_cbor:
    path: ../cadence/packages/cadence_cbor
```

When the package is on pub.dev, use `dart pub add cadence_cbor`.

## Example

Give the codecs to `App.build`. The order is the order of the server:

<!-- sample: ../../documentation/samples/lib/guides/codecs.dart#app -->
```dart
/// Builds the app with four codecs and `gzip`.
///
/// The order of the codecs is the order of the server: with no `Accept`, or with `*/*`, the response is JSON.
Checked<App<NotesDeps, NotesDeps>> buildMultiFormatApp(NotesDeps root) => App.build<NotesDeps, NotesDeps>(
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

[example/README.md](example/README.md) has one more example. 

## The encoding

| Data | CBOR |
|---|---|
| `null`, `bool` | simple 22, simple 20/21 |
| `int`, `BigInt` | major 0/1, or tag 2/3 if the value needs more than 64 bits |
| `double` | major 7 float (64 bits) |
| `String` | major 3 |
| `DataBytes` | major 2 |
| `DataTimestamp` | tag 0 (RFC 3339 text). The codec also reads tag 1 (epoch). |
| `DataDecimal` | tag 4 (decimal fraction) |
| `List`, `Map<String, Object?>` | major 4, major 5 with text keys only |

A problem is `application/problem+cbor`, with the members of RFC 9457, as in `application/problem+json`. Give
`CborCodec(problemType: MediaType('application', 'cbor'))` for one media type for each body.

## Its place in the packages

- It depends on `cadence` and `cadence_contract`. It has its own CBOR code, with no other package.
- A client can use the same codec to read the responses.

`dart run tool/check_imports.dart` checks the rules of the packages. See
[Packages](../../documentation/reference/packages.md).

## Documentation

- [Codecs and compression](../../documentation/guides/codecs.md)
- [Negotiation](../../documentation/concepts/negotiation.md)
