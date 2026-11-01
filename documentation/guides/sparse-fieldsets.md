# Sparse fieldsets

Let a client ask for only some fields of a response, or for a response with no field that it does not need, so
that the response is smaller. This page describes cadence
0.1, a pre-release.

## When to use it

| Task | Use |
|---|---|
| A client needs two fields of a large resource | `?fields=title,author.name` |
| A screen shows a list with only the names | `?fields=name` on a page: each item keeps the name |
| A client needs all the fields except a large one | `?fields=-description` |
| The handler must read less from the store | Not this feature. The handler still reads the whole resource |

## Setup

Give `Endpoint.fields` the paths that a client can select. A path is the keys of the objects, with a dot between
them:

<!-- sample: ../samples/lib/guides/sparse_fieldsets.dart#endpoint -->
```dart
/// `GET /books/:id`. A client can select the title, the author or the name of the author, and the price.
static const getBook = Endpoint.get(
  '/books/:id',
  name: 'GetBook',
  incoming: RequestContract(name: 'IncomingGetBook', read: _readId),
  authentication: .none,
  issues: {NotFound.info},
  responses: {200: ResponseSpec.of(Book.contract), 304: ResponseSpec.empty()},
  fields: FieldSelection.allow({'id', 'title', 'author', 'author.name', 'price'}),
);
```

The default is `FieldSelection.none`: the engine does not read `?fields=`, and the response is always whole.

## What the engine does

1. The engine reads `?fields=` with the other parts of the request. The incoming contract does not see the
   parameter, so a strict query still accepts it.
2. A path that the endpoint does not allow is an issue. Its issues come back with the issues of the contract.
3. The handler runs as before, and gives the whole value.
4. After `toData` and before the codec, the engine keeps only the selected paths of the Data, and then removes the
   excluded paths.

These are the rules of a selection:

| Rule | Example |
|---|---|
| A list in the path applies the rest of the path to each item | `tags.name` keeps the name of each tag |
| A shorter path keeps the whole value | `author` and `author.name` keep the whole author |
| A path that is not in the Data gives no key | A `null` author stays `null` |
| In a page, the paths apply to each item, and the key `page` stays | The cursors still work |
| An empty selection gives the whole response | `?fields=` |
| A `-` before a path removes it, and the other fields stay | `-description` gives each field except the description |
| The engine keeps the included paths, then removes the excluded paths | `author,-author.email` keeps the author with no email |
| A client can exclude only a path that the endpoint allows | `-isbn` gives `400` if `isbn` is not in `FieldSelection.allow` |

## ETags and caches

A selection is an other representation of the resource, so it has an other entity tag. The engine makes the tag
from the tag of the resource, the selected paths and the excluded paths. Thus the same selection gives the same tag, and
`If-None-Match` with it gives `304`. A tag that the handler gives in its reply changes in the same way. `Vary`
does not change, because the query is a part of the URI.

## Issues and statuses

| Request | Status | Issue |
|---|---|---|
| A path that the endpoint does not allow, included or excluded | 400 | `cadence.field_not_selectable` at `/query/fields`, with `path` and `allowed` |

## API descriptions and clients

- The contract snapshot has the sorted paths as `fields`. A lost path is a breaking change, and a new path is not.
- The OpenAPI document gives the query parameter `fields`: an array of the paths, with a comma between them. Its
  `enum` has each path, and each path with a `-` before it.
- The Dart client of `cadence_treble` sends `?fields=` with the options `fields` and `excludeFields` of
  `Endpoint.call`.

## Tests

<!-- sample: ../samples/test/sparse_fieldsets_test.dart#test -->
```dart
void main() {
  final app = MkApp(routes: SparseFieldsets.routes, dependencies: 'none');

  test('?fields= keeps only the selected fields', () async {
    final res = await app.send(MkRequest.get('/books/bk_1').query('fields', 'title,author.name'));
    expect(res, hasStatus(200));
    expect(res.data, {
      'title': 'The Hobbit',
      'author': {'name': 'J. R. R. Tolkien'},
    });
  });

  test('a - before a path removes that field, and keeps the others', () async {
    final res = await app.send(MkRequest.get('/books/bk_1').query('fields', '-price'));
    expect(res.data, {
      'id': 'bk_1',
      'title': 'The Hobbit',
      'author': {'name': 'J. R. R. Tolkien'},
    });
    final both = await app.send(MkRequest.get('/books/bk_1').query('fields', 'author,price,-author.name'));
    expect(both.data, {'author': <String, Object?>{}, 'price': 1299});
  });

  test('a selection has its own ETag, and a GET again with it gives 304', () async {
    final first = await app.send(MkRequest.get('/books/bk_1').query('fields', 'title'));
    final etag = first.headers.first('etag');
    expect(etag, isNot('"bk_1.1"'));
    final again = MkRequest.get('/books/bk_1').query('fields', 'title').header('if-none-match', etag ?? '');
    expect(await app.send(again), hasStatus(304));
  });

  test('a field that the endpoint does not allow gives 400', () async {
    final res = await app.send(MkRequest.get('/books/bk_1').query('fields', 'title,isbn'));
    expect(res, allOf(hasStatus(400), hasIssue(code: 'cadence.field_not_selectable', pointer: '/query/fields')));
  });
}
```

## Limits

- The handler reads the whole resource. The selection does not change the query to the store.
- There is no JSON:API form (`fields[type]=a,b`) and no Google form (`fields=a,b(c)`).
- A problem always has all its fields.

