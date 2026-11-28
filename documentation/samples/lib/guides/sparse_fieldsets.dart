/// The samples of the guide to sparse fieldsets.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// The books and the routes of the samples.
abstract final class SparseFieldsets {
  /// The books of the samples.
  static const books = {
    'bk_1': Book('bk_1', 'The Hobbit', 'J. R. R. Tolkien', 1299),
    'bk_2': Book('bk_2', 'Dune', 'Frank Herbert', 1499),
  };

  // #docregion endpoint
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
  // #enddocregion endpoint

  /// The routes of the app.
  static final routes = [Route.of(getBook, (_) => const GetBookHandler())];
}

/// A book of the library, with its author and its price.
final class Book {
  /// Makes the book.
  const Book(this.id, this.title, this.author, this.price);

  /// The public id, for example `bk_1`.
  final String id;

  /// The title.
  final String title;

  /// The name of the author.
  final String author;

  /// The price in cents.
  final int price;

  /// The contract of the response.
  static const contract = Contract<Book>(name: 'OutgoingBook', schema: ObjectRule(_read), toData: _toData);

  static Checked<Book> _read(ObjectReader f) {
    final id = f.required('id', const TextRule());
    final title = f.required('title', const TextRule());
    final author = f.required('author', const ObjectRule(_readAuthor));
    final price = f.required('price', const Integer(min: 0));
    return f.build(() => Book(id.value, title.value, author.value, price.value));
  }

  static Checked<String> _readAuthor(ObjectReader f) {
    final name = f.required('name', const TextRule());
    return f.build(() => name.value);
  }

  static Map<String, Object?> _toData(Book book) => {
    'id': book.id,
    'title': book.title,
    'author': {'name': book.author},
    'price': book.price,
  };
}

/// Gives one book, with the entity tag `"<id>.1"`.
final class GetBookHandler extends ResourceHandler<String, Book> {
  /// Makes the handler.
  const GetBookHandler();

  @override
  Future<Lookup<Book>> load(String incoming, RequestContext ctx) async => switch (SparseFieldsets.books[incoming]) {
    final book? => Lookup.found(book),
    null => Lookup.missing(kind: NotFound('book', id: incoming)),
  };

  @override
  String etag(Book resource) => '"${resource.id}.1"';

  @override
  Future<Reply> handleFound(String incoming, Book resource, RequestContext ctx) async =>
      Reply.ok(Book.contract.of(resource));
}

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule(minLength: 1));
  return r.build(() => id.value);
}
