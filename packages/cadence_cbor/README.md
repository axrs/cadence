# cadence_cbor

The CBOR codec for cadence (RFC 8949).

Status: **pre-release**.

```dart
final app = App.build(
  routes: routes,
  root: root,
  codecs: CodecRegistry([JsonCodec(), CborCodec()], fallback: JsonCodec()),
);
```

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
