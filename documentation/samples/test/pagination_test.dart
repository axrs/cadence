import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/guides/pagination.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

// #docregion fake
/// A fake store. `InMemoryKeyset` pages the books with the same rules as a keyset store.
final class FakeBookStore implements BookStore {
  /// The books.
  var books = <Book>[];

  static final _keyset = InMemoryKeyset<Book, BookSort>(
    sorts: {BookSort.title: (b) => b.title, BookSort.year: (b) => b.year},
    tieBreaker: (b) => b.id,
  );

  @override
  Future<Checked<Page<Book>>> list(PageRequest<BookSort> page, BookFilter filter) async =>
      Pass(_keyset.page(books.where(filter.matches).toList(), page));
}
// #enddocregion fake

// #docregion test
void main() {
  final store = FakeBookStore();
  final app = MkApp<BookStore>(
    routes: libraryRoutes,
    dependencies: store,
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
// #enddocregion test
