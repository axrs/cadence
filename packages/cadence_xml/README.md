# cadence_xml

The XML codec for cadence. A client that sends `Accept: application/xml` gets the same data as a JSON client,
in the XML shape of RFC 9457 appendix B.

## What it does

- **`XmlCodec`.** Reads and writes the bodies of requests and responses as XML, and the problems as
  `application/problem+xml`.
- **One shape for each body.** A map is one element for each key, and a list is one `<i>` element for each item.
- **Text values.** XML has no types, so the engine parses an XML body as it parses a form.

## Install

Add the package to the dependencies of the service:

```yaml
dependencies:
  cadence_xml: ^1.0.0
```

The package is not on pub.dev yet. Until then, `pubspec_overrides.yaml` gives the path of a checkout: see
[Add a package of cadence](../../documentation/getting-started/installation.md#add-a-package-of-cadence). After that,
`dart pub add cadence_xml` adds it.

## Example

Give the codecs to `App.build`. The order is the order of the server:

<!-- sample: ../../documentation/samples/lib/guides/codecs.dart#app -->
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

[example/README.md](example/README.md) has one more example. 

## The shape

Each body has the shape of RFC 9457 appendix B:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<data xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  <id>prd_1</id>
  <tags><i>lamp</i><i>desk</i></tags>
  <price><amount>19.95</amount><currency>AUD</currency></price>
  <description xsi:nil="true"/>
  <images/>
</data>
```

| Data | XML |
|---|---|
| `Map<String, Object?>` | one child element for each key. A key must be an XML name, not `i`, and not start with `xml` |
| `List` | one `<i>` element for each item |
| `null` | `xsi:nil="true"` |
| an empty text, list or map | an element with no content |
| `int`, `double`, `bool`, `BigInt` | their text |
| `DataTimestamp`, `DataBytes`, `DataDecimal` | RFC 3339, base64url, the decimal text, as in JSON |

XML has no types. A decoded body has texts, lists, maps and `null` only, so the engine parses it with
`Coercion.fromText`, as for a form. An empty element is an empty text, and a list rule reads it as an empty list.

A problem is `application/problem+xml`, with the root `<problem xmlns="urn:ietf:rfc:7807">` of RFC 9457 appendix B.

## Its place in the packages

- It depends on `cadence`, `cadence_contract` and `xml`.
- A client can use the same codec to read the responses.

`dart run tool/check_imports.dart` checks the rules of the packages. See
[Packages](../../documentation/reference/packages.md).

## Documentation

- [Codecs and compression](../../documentation/guides/codecs.md)
- [Negotiation](../../documentation/concepts/negotiation.md)
