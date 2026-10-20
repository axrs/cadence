/// The samples of the guide to pagination, filters and sorts.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// A book of the library.
final class Book {
  /// Makes the book.
  const Book(this.id, this.title, {required this.year, required this.genre});

  /// The id, for example `bk_1`.
  final String id;

  /// The title.
  final String title;

  /// The year of the book.
  final int year;

  /// The genre, for example `poetry`.
  final String genre;

  /// The contract of a book in a response.
  static const contract = Contract<Book>(name: 'Book', schema: ObjectRule(_read), toData: _toData);

  static Checked<Book> _read(ObjectReader f) {
    final id = f.required('id', const TextRule());
    final title = f.required('title', const TextRule());
    final year = f.required('year', const Integer());
    final genre = f.required('genre', const TextRule());
    return f.build(() => Book(id(), title(), year: year(), genre: genre()));
  }

  static Object? _toData(Book b) => {'id': b.id, 'title': b.title, 'year': b.year, 'genre': b.genre};
}

// #docregion filters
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
    final genre = f.field('genre', const TextRule(maxLength: 32), ops: const {FilterOp.eq, FilterOp.in_});
    final year = f.field('year', const Integer(min: 0, max: 3000), ops: const {FilterOp.gte, FilterOp.lt});
    final title = f.field('title', const TextRule(minLength: 1, maxLength: 64), ops: const {FilterOp.prefix});
    return f.build(() => BookFilter(genre: genre(), year: year(), title: title()));
  }

  /// Whether the [book] agrees with each condition. A store of SQL makes a `WHERE` from the conditions instead.
  bool matches(Book book) =>
      _all(genre, (c) => c.values.contains(book.genre)) &&
      _all(year, (c) => c.op == FilterOp.gte ? book.year >= c.values.single : book.year < c.values.single) &&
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
    return r.build(() => IncomingListBooks(page(), filter()));
  }
}

/// `GET /books`: one page of books, with filters and sorts.
final listBooks = Endpoint<IncomingListBooks>.get(
  '/books',
  name: 'ListBooks',
  incoming: IncomingListBooks.contract,
  authentication: Authentication.none,
  responses: {200: ResponseSpec.page(Book.contract)},
);
// #enddocregion filters

// #docregion handler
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
// #enddocregion handler

/// The routes of the library.
final libraryRoutes = <Route<Object?, BookStore>>[
  Route<IncomingListBooks, BookStore>.of(listBooks, ListBooksHandler.new),
];
