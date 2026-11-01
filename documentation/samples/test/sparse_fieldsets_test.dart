import 'package:cadence_doc_samples/guides/sparse_fieldsets.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

// #docregion test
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
// #enddocregion test
