# Pagination, filters and sorts

Give a large list one page at a time, let the client choose the sort and filter the items, and keep each page
correct while other clients add and remove items.

For a complete service that you can run, see the recipe
[A list with filters and cursors](../cookbook/list-with-cursors.md).

## When to use it

Use it for each endpoint that gives a list that can grow. A list without a limit gets slower and larger with each
new row.

```http
GET /books?limit=10&sort=-year,title&filter[genre][in]=poetry,drama&filter[year][gte]=1900
```

| Parameter | Value |
|---|---|
| `limit` | The number of items. The endpoint has a default and a maximum |
| `sort` | Sort keys, separated by commas. `-` is descending |
| `cursor` | The cursor of the next or the previous page, from the response |
| `filter[field]` | The same as `filter[field][eq]` |
| `filter[field][op]` | `eq`, `ne`, `gt`, `gte`, `lt`, `lte`, `in` (separated by commas), `prefix`, `exists` |

## Setup

Declare the sorts, the filters and the paging rules in the contract:

<!-- sample: ../samples/lib/guides/pagination.dart#filters -->
```dart
/// The sorts of the list.
enum BookSort {
  /// By title.
  title,

  /// By year.
  year,
}

/// The filters of the list. Each filter names its operators; another operator gets `422`.
final class BookFilter {
  /// Makes the filters.
  const BookFilter({this.genre, this.year, this.title});

  /// `filter[genre]=poetry` or `filter[genre][in]=poetry,drama`.
  final Filter<String>? genre;

  /// `filter[year][gte]=1900&filter[year][lt]=2000`.
  final Filter<int>? year;

  /// `filter[title][prefix]=The`.
  final Filter<String>? title;

  /// The filter set.
  static const set = FilterSet<BookFilter>('BookFilter', _read);

  static Checked<BookFilter> _read(FilterReader f) {
    final genre = f.field('genre', const TextRule(maxLength: 32), ops: const {.eq, .in_});
    final year = f.field('year', const Integer(min: 0, max: 3000), ops: const {.gte, .lt});
    final title = f.field('title', const TextRule(minLength: 1, maxLength: 64), ops: const {.prefix});
    return f.build(() => BookFilter(genre: genre.value, year: year.value, title: title.value));
  }

  /// Whether the [book] agrees with each condition. A store of SQL makes a `WHERE` from the conditions instead.
  bool matches(Book book) =>
      _all(genre, (c) => c.values.contains(book.genre)) &&
      _all(year, (c) => c.op == .gte ? book.year >= c.values.single : book.year < c.values.single) &&
      _all(title, (c) => book.title.startsWith(c.values.single));

  static bool _all<V>(Filter<V>? filter, bool Function(Condition<V> c) test) =>
      filter == null || filter.conditions.every(test);
}

/// A request for one page of books.
final class IncomingListBooks {
  /// Makes the request.
  const IncomingListBooks(this.page, this.filter);

  /// The limit, the sort and the cursor.
  final PageRequest<BookSort> page;

  /// The filters.
  final BookFilter filter;

  /// The paging rules: by title by default, 10 books for each page, 50 at most.
  static const paging = Paging<BookSort>.cursor(
    sorts: BookSort.values,
    defaultSort: 'title',
    tieBreaker: 'id',
    limit: 10,
    maxLimit: 50,
  );

  /// The contract of the request.
  static const contract = RequestContract<IncomingListBooks>(name: 'IncomingListBooks', read: _read);

  static Checked<IncomingListBooks> _read(RequestReader r) {
    final page = r.page(paging);
    final filter = r.filters(BookFilter.set);
    return r.build(() => IncomingListBooks(page.value, filter.value));
  }
}

/// `GET /books`: one page of books, with filters and sorts.
final listBooks = Endpoint<IncomingListBooks>.get(
  '/books',
  name: 'ListBooks',
  incoming: IncomingListBooks.contract,
  authentication: .none,
  responses: {200: ResponseSpec.page(Book.contract)},
);
```

The handler gives the request to the store, and the page to `Reply.page`:

<!-- sample: ../samples/lib/guides/pagination.dart#handler -->
```dart
/// The store of the books. A real store pages with a keyset in SQL or in DynamoDB.
abstract interface class BookStore {
  /// Gives the page of the books that agree with the [filter].
  Future<Checked<Page<Book>>> list(PageRequest<BookSort> page, BookFilter filter);
}

/// Gives one page of books. The engine signs the cursors and writes the `Link` header.
final class ListBooksHandler extends ActionHandler<IncomingListBooks> {
  /// Makes the handler.
  const ListBooksHandler(this.books);

  /// The store.
  final BookStore books;

  @override
  Future<Reply> handle(IncomingListBooks incoming, RequestContext ctx) async =>
      Reply.from(await books.list(incoming.page, incoming.filter), (page) => Reply.page(Book.contract, page));
}
```

The app needs a key that signs the cursors: `App.build(paging: PagingPolicy(keys: [cursorKey]))`.
[Step 8 of the tutorial](../tutorial/step-08.md#the-cursor-key) shows where the key comes from. `App.build`
fails if a route has cursor paging and the app has no key.

## The store

A cursor holds the sort values of the last item of the page, so the next page starts after that item. This is
keyset paging: it is fast on a large table, and an insert or a delete does not move the other items between
pages. The `PgKeyset` of `cadence_sql` makes the parts of the query:

<!-- sample: ../../examples/tutorial/step_08/lib/service/pg_product_store.dart#list -->
```dart
@override
Future<Checked<Page<Product>>> list(PageRequest<ListSort> request) => _run(
  (tx) async => switch (PgKeyset.of(request, columns: listColumns, tieBreaker: listTieBreaker)) {
    Fail(:final issues) => Fail(issues),
    Pass(value: final keyset) => (await tx.execute(
      Sql.indexed(
        'SELECT product_id, name, price_cents, version FROM products '
        'WHERE ${keyset.boundary} ORDER BY ${keyset.orderBy} LIMIT ${keyset.fetch}',
        substitution: '?',
      ),
      parameters: keyset.params,
    )).map((rows) => keyset.page([for (final row in rows) _read(row)])),
  },
);
```

A filter is a list of conditions, each an operator and its values. The store changes them into its query. The
sample matches them in memory with `BookFilter.matches`. Make an index for each sort, with the tie-breaker last;
`cadence routes --indexes --sql` writes the `CREATE INDEX` statements from the sorts of each endpoint.

## The response

```json
{
  "items": [{"id": "bk_3", "title": "Ariel", "year": 1965, "genre": "poetry"}],
  "page": {"limit": 10, "next": "eyJ2Ijox…", "prev": null}
}
```

The `Link` header has the same cursors as URLs, with `rel="next"` and `rel="prev"`. A cursor is signed, not
encrypted: a client can read it, but cannot change it.

## Options

| `Paging.cursor` option | Default | What it does |
|---|---|---|
| `sorts` | Required | The fields that a client can sort by |
| `defaultSort` | Required | The sort when the query has none, for example `-createdAt,name` |
| `tieBreaker` | Required | A unique field, added last to each sort |
| `limit` | 20 | The number of items when the query has no `limit` |
| `maxLimit` | 100 | A larger `limit` gets 422. It is never cut quietly |
| `total` | `false` | Allow a client to ask for the total number of items |
| `prev` | `true` | Give the cursor of the previous page |

`Paging.offset(maxOffset:)` gives `?offset=` pages instead. Use it only for a small table where a client must go
to a page by its number: a large offset is slow, and an insert moves the items of each later page.
`PagingPolicy(keys:, expiry:)` sets the keys and the life of a cursor (24 hours by default).

## Issues and statuses

| Issue | Status | When |
|---|---|---|
| `cadence.too_large` | 422 | `limit` is over `maxLimit`. The pointer is `/query/limit` |
| `cadence.not_one_of` | 422 | A sort that the endpoint does not have (at `/query/sort/<index>`), or an operator that the filter does not have |
| `cadence.duplicate_item` | 422 | A sort key occurs two times |
| `cadence.unknown_field` | 422 | A filter that the set does not have, with a `DidYouMean` hint |
| `cadence.invalid_cursor` | 422 | The cursor was changed, or the app did not sign it |
| `cadence.cursor_mismatch` | 422 | The cursor is from a query with other filters or another sort |
| `cadence.cursor_expired` | 422 | The cursor is older than its expiry. Start from the first page |

## Tests

A fake store pages with `FakeKeyset` from `cadence_test`, which has the rules of a keyset store:

<!-- sample: ../samples/test/pagination_test.dart#fake -->
```dart
/// A fake store. `FakeKeyset` pages the books with the same rules as a keyset store.
final class FakeBookStore implements BookStore {
  /// The books.
  var books = <Book>[];

  static final _keyset = FakeKeyset<Book, BookSort>(
    sorts: {BookSort.title: (b) => b.title, BookSort.year: (b) => b.year},
    tieBreaker: (b) => b.id,
  );

  @override
  Future<Checked<Page<Book>>> list(PageRequest<BookSort> page, BookFilter filter) async =>
      Pass(_keyset.page(books.where(filter.matches).toList(), page));
}
```

`expectPagination` seeds items with equal sort values, reads every page of each sort in both directions, and
checks that each item comes one time. It also checks a changed cursor, a cursor of another sort, and a limit that
is too large:

<!-- sample: ../samples/test/pagination_test.dart#test -->
```dart
void main() {
  final store = FakeBookStore();
  final app = MkApp<BookStore>(
    routes: libraryRoutes,
    deps: store,
    work: const UnitOfWork.none(reason: 'the books are in memory'),
  );

  List<Book> books(int count) => [
    for (var i = 0; i < count; i++) Book('bk_$i', 'Book ${i % 7}', year: 1900 + i % 5, genre: 'poetry'),
  ];

  test('ListBooks keeps the paging contract, for each sort and each direction', () async {
    await expectPagination(app, listBooks, seed: (count) => store.books = books(count));
  });

  test('the filters keep only the books that agree with each condition', () async {
    store.books = [
      const Book('bk_1', 'The Waves', year: 1931, genre: 'novel'),
      const Book('bk_2', 'The Prelude', year: 1850, genre: 'poetry'),
      const Book('bk_3', 'Ariel', year: 1965, genre: 'poetry'),
    ];
    final res = await app.send(
      MkRequest.get('/books').query('filter[genre][in]', 'novel,poetry').query('filter[year][gte]', '1900'),
    );
    expect([for (final item in (res.data! as Map)['items'] as List) (item as Map)['id']], ['bk_3', 'bk_1']);
  });

  test('an unknown filter, an operator that the field does not have, and an unknown sort get 422', () async {
    final typo = await app.send(MkRequest.get('/books').query('filter[genra]', 'poetry'));
    expect(typo, hasIssue(code: 'cadence.unknown_field', pointer: '/query/filter/genra'));
    final op = await app.send(MkRequest.get('/books').query('filter[title][eq]', 'Ariel'));
    expect(op, allOf(hasProblem(status: 422), hasIssue(code: 'cadence.not_one_of')));
    final sort = await app.send(MkRequest.get('/books').query('sort', 'genre'));
    expect(sort, hasIssue(code: 'cadence.not_one_of', pointer: '/query/sort/0'));
  });
}
```

To also check the order of the items, give `sortValue`, a function that reads the value of a sort from an item,
for example `sortValue: (item, sort) => item[sort]`. Without it, a store that ignores the sort still passes.

A client can also ask for only some fields of each item, with `?fields=name`. See
[sparse fieldsets](sparse-fieldsets.md).

## Limits

- A sort column must have no `NULL`, because SQL does not compare `NULL` with `<` or `>`.
- `total` counts all the rows, which is slow on a large table.
- A cursor is valid only with the same filters and sort. A client that changes a filter starts from the first
  page.
