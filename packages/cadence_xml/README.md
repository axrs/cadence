# cadence_xml

The XML codec for cadence.

Status: **pre-release**.

```dart
final app = App.build(
  routes: routes,
  root: root,
  codecs: CodecRegistry([JsonCodec(), XmlCodec()], fallback: JsonCodec()),
);
```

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
