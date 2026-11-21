# OpenAPI, JSON Schema and CDDL

Describe the API for clients that do not use Dart: an OpenAPI 3.1 document for each version, a JSON Schema for
each contract, CDDL for the CBOR bodies, and AsyncAPI for the events. Each one comes from the contracts, so it
cannot disagree with the code. This page describes cadence 0.1, a pre-release.

## When to use it

| You want | Use |
|---|---|
| An OpenAPI file in the repository or in a pipeline | `cadence openapi --out openapi.json` |
| The document from the running service | `openApiRoutes(...)`, at `GET /openapi.json` |
| A page that shows the document in a browser | `openApiRoutes(...)`, at `GET /openapi` |
| The JSON Schema or the CDDL of one contract | `cadence contracts <Name>`, or `JsonSchemaWriter` in code |
| The events of the outbox | `cadence openapi --asyncapi` |
| A Dart client | The [contracts package](../concepts/contracts.md) itself, not a generated client |

## Setup

On the command line, `cadence openapi` writes the document of each version:

```sh
cadence openapi --out openapi.json --server https://api.example.com
```

With two or more versions, each file has its version before the extension, for example `openapi.v2.json`. Add
`--api-version 2` for one version only.

To serve the document from the app, add the routes. They are hidden: the document and the snapshot do not have
them:

<!-- sample: ../samples/lib/clients/openapi.dart#routes -->
```dart
/// The routes of the notes, and the routes that serve their OpenAPI document at `/openapi.json`.
List<Route<Object?, NotesDeps>> routesWithOpenApi() {
  final routes = <Route<Object?, NotesDeps>>[Route.of(getNote, (deps) => GetNoteHandler(deps.notes))];
  return [
    ...routes,
    ...openApiRoutes(routes, title: 'notes', servers: ['https://api.example.com']),
  ];
}
```

The route gives the document of the API version of the request, with an `ETag`. A client that sends
`If-None-Match` gets `304`. The default is that each caller can read the document; give `authentication` and
`access` to change this. In production, `expectSecureDefaults` fails for a document that each caller can read,
unless the test allows it.

Give `versions:` the same `VersionPolicy` as `App.build`, so the document tells a client how to ask for its version.
`cadence openapi` reads the policy of the app itself:

| The policy has | The document has |
|---|---|
| A path source, for example `/v{version}` | The prefix in each server URL, for example `https://api.example.com/v2` |
| A header or a query source | A parameter with the version on each operation. It is required if the policy requires a version and has no path source |
| A deprecated version | `deprecated: true` on each operation, and the sunset date in `x-sunset` |

The same routes serve a page for a person in a browser at `GET /openapi`. The page shows the operations by tag,
with their parameters, request and response schemas, documented issues and examples, and a box to find an
operation. It reads `openapi.json` of the same version, so `/v2/openapi` shows version 2. The app serves the script
and the stylesheet of the page at `/openapi/viewer.js` and `/openapi/viewer.css`: the page needs no internet, and
its `Content-Security-Policy` adds no host. The page only shows the document. It sends no request to the API.

The page has the same `authentication`, `access` and `cache` as the document. To use Redoc or Swagger UI from a CDN,
give `ui: OpenApiUi.redoc(url)` or `OpenApiUi.swagger(script, stylesheet)`. To serve only the JSON document, give
`ui: OpenApiUi.none`.

## Options

| `openApiRoutes` option | Default | What it does |
|---|---|---|
| `title` | None | The title of the document. `cadence openapi` uses the name of the package |
| `path` | `/openapi` | The document is at `<path>.json`, and the page at `<path>` |
| `mediaTypes` | `application/json` | The media types of the bodies. Give the media types of your codecs |
| `servers` | `/` | The base URLs of the API |
| `securitySchemes` | One bearer scheme | The security schemes of the document |
| `authentication`, `access`, `authenticator` | Each caller | Who can read the document |
| `cache` | None | The `Cache-Control` of the document |
| `ui` | `OpenApiUi.builtIn` | The page at `<path>`: the viewer of cadence, Redoc or Swagger UI from a URL that you give, or `OpenApiUi.none` for no page |

## What the document has

- Each route that is not hidden, with its path parameters, its query, its headers, its body and each response.
- The security of each route, and the problems that the engine can give: `400`, `401`, `403`, `415` and a
  `default` problem with the `issues` of cadence.
- The schemas as JSON Schema 2020-12. A constraint that JSON Schema has no form for, for example `trim` or the
  scale of a decimal, goes into `x-cadence`. A validator ignores it.
- The documented codes of each problem response, in `x-cadence-issues`.

If the app has a namespace (`App.build(namespace: 'shop')`), give the same `namespace` to `openApiRoutes`. Then the
keys are `x-shop` and `x-shop-issues`, and the codes are `shop.not_found`, as the client sees them.

## JSON Schema and CDDL

`JsonSchemaWriter` gives the JSON Schema of one contract:

<!-- sample: ../samples/lib/clients/openapi.dart#schema -->
```dart
/// The JSON Schema 2020-12 document of a note, for a client that has no Dart.
Map<String, Object?> noteSchema() => JsonSchemaWriter().document(Note.contract.describe());
```

`cadence contracts Note` writes the uses of the contract, its JSON Schema and its CDDL. The CDDL describes the
body as `CborCodec` writes it: a timestamp is `tdate`, a decimal is `decfrac` and bytes are `bstr`.

## Tests

<!-- sample: ../samples/test/clients_openapi_test.dart#test -->
```dart
final app = MkApp<NotesDeps>(
  routes: routesWithOpenApi(),
  dependencies: (notes: NoteStore({'nte_1': const Note('Buy milk')})),
  work: const UnitOfWork.none(reason: 'the notes are in memory'),
);

test('the app serves its OpenAPI document, with an ETag', () async {
  final res = await app.send(MkRequest.get('/openapi.json'));
  expect(res, hasStatus(200));
  expect(res.data, containsPair('openapi', '3.1.0'));
  expect((res.data as Map?)?['paths'], contains('/notes/{noteId}'));

  final etag = res.headers.first('etag')!;
  expect(await app.send(MkRequest.get('/openapi.json').header('if-none-match', etag)), hasStatus(304));
});

test('a note has a JSON Schema with no other properties', () {
  expect(noteSchema(), {
    r'$schema': 'https://json-schema.org/draft/2020-12/schema',
    'title': 'Note',
    'type': 'object',
    'properties': {
      'text': {'type': 'string'},
    },
    'required': ['text'],
    'additionalProperties': false,
  });
});
```

`cadence diff <git-ref>` compares the contract snapshots with their files at a git reference, and gives `1` for a
breaking change. See [contract snapshots](../testing/contracts.md#snapshots).

## Limits

- There is no generator of TypeScript or other clients in cadence. Give the OpenAPI document to a generator of
  your choice.
- The CDDL writer is in the command line only.

