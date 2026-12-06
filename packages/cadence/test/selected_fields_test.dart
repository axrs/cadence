import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// The contract, the Data and the selection of the tests.
abstract final class SelectedFieldsTest {
  /// A note, with a nested price and a list of tags. The Data is the value itself.
  static const note = Contract<Map<String, Object?>>(
    name: 'OutgoingNote',
    schema: ObjectRule(_readNote),
    toData: _same,
  );

  static const noteData = {
    'id': 'n1',
    'title': 'Milk',
    'price': {'amount': '1.50', 'currency': 'NZD'},
    'tags': [
      {'name': 'home', 'colour': 'red'},
      {'name': 'food', 'colour': 'blue'},
    ],
  };

  static const selection = FieldSelection.allow({'title', 'price', 'price.amount', 'tags.name', 'name'});
}

Checked<Map<String, Object?>> _readNote(ObjectReader f) {
  final id = f.required('id', const TextRule());
  final title = f.required('title', const TextRule());
  final price = f.required('price', const ObjectRule(_readPrice));
  final tags = f.required('tags', const Many(ObjectRule(_readTag)));
  return f.build(() => {'id': id.value, 'title': title.value, 'price': price.value, 'tags': tags.value});
}

Checked<Map<String, Object?>> _readPrice(ObjectReader f) {
  final amount = f.required('amount', const TextRule());
  final currency = f.required('currency', const TextRule());
  return f.build(() => {'amount': amount.value, 'currency': currency.value});
}

Checked<Map<String, Object?>> _readTag(ObjectReader f) {
  final name = f.required('name', const TextRule());
  final colour = f.required('colour', const TextRule());
  return f.build(() => {'name': name.value, 'colour': colour.value});
}

Map<String, Object?> _same(Map<String, Object?> value) => value;

Checked<String> readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

/// Finds each note, with the strong tag `"n1.1"`.
final class GetNoteHandler extends ResourceHandler<String, String> {
  const GetNoteHandler();

  @override
  Future<Lookup<String>> load(String incoming, RequestContext ctx) async => Lookup.found(incoming);

  @override
  String etag(String resource) => '"n1.1"';

  @override
  Future<Reply> handleFound(String incoming, String resource, RequestContext ctx) async =>
      Reply.ok(SelectedFieldsTest.note.of(SelectedFieldsTest.noteData));
}

/// Gives a page of two notes, with a next cursor.
final class ListNotesHandler extends ActionHandler<PageRequest<NoteSort>> {
  const ListNotesHandler();

  @override
  Future<Reply> handle(PageRequest<NoteSort> incoming, RequestContext ctx) async => Reply.page(
    SelectedFieldsTest.note,
    Page(
      items: const [SelectedFieldsTest.noteData, SelectedFieldsTest.noteData],
      request: incoming,
      next: const ['n1'],
    ),
  );
}

enum NoteSort { id }

final MkApp<String> app = MkApp(
  routes: [
    Route.of(
      const Endpoint<String>.get(
        '/notes/:id',
        name: 'GetNote',
        incoming: RequestContract(name: 'IncomingGetNote', read: readId, strictQuery: true),
        authentication: .none,
        responses: {200: ResponseSpec.of(SelectedFieldsTest.note), 304: ResponseSpec.empty()},
        fields: SelectedFieldsTest.selection,
      ),
      (_) => const GetNoteHandler(),
    ),
    Route.of(
      Endpoint.get(
        '/notes',
        name: 'ListNotes',
        incoming: RequestContract(
          name: 'IncomingListNotes',
          read: (r) {
            final page = r.page(
              const Paging.cursor(sorts: NoteSort.values, defaultSort: 'id', tieBreaker: 'id', limit: 2),
            );
            return r.build(() => page.value);
          },
        ),
        authentication: .none,
        responses: {200: ResponseSpec.page(SelectedFieldsTest.note)},
        fields: SelectedFieldsTest.selection,
      ),
      (_) => const ListNotesHandler(),
    ),
  ],
  deps: 'deps',
  paging: const PagingPolicy(keys: ['a-key-of-thirty-two-bytes-or-more']),
);

void main() {
  group('SelectedFields.keep', () {
    test('keeps the selected paths, in objects and in each item of a list', () {
      expect(const SelectedFields(['title', 'price.amount', 'tags.name']).keep(SelectedFieldsTest.noteData), {
        'title': 'Milk',
        'price': {'amount': '1.50'},
        'tags': [
          {'name': 'home'},
          {'name': 'food'},
        ],
      });
    });

    test('a shorter path keeps the whole value, and a path that is not in the Data gives no key', () {
      expect(const SelectedFields(['price', 'price.amount', 'name']).keep(SelectedFieldsTest.noteData), {
        'price': {'amount': '1.50', 'currency': 'NZD'},
      });
    });

    test('removes the excluded paths, in objects and in each item of a list', () {
      expect(
        const SelectedFields([], excluded: ['price.currency', 'tags.colour', 'id']).keep(SelectedFieldsTest.noteData),
        {
          'title': 'Milk',
          'price': {'amount': '1.50'},
          'tags': [
            {'name': 'home'},
            {'name': 'food'},
          ],
        },
      );
    });

    test('keeps the included paths first, then removes the excluded paths', () {
      expect(
        const SelectedFields(['title', 'price'], excluded: ['price.currency', 'title', 'name']).keep(
          SelectedFieldsTest.noteData,
        ),
        {
          'price': {'amount': '1.50'},
        },
      );
    });

    test('SelectedFields.all keeps the whole Data', () {
      expect(SelectedFields.all.keep(SelectedFieldsTest.noteData), same(SelectedFieldsTest.noteData));
    });

    for (final (name, selection) in const [
      ('an included path', SelectedFields(['title'], inItems: true)),
      ('excluded paths', SelectedFields([], excluded: ['tags', 'price', 'id'], inItems: true)),
    ]) {
      test('in a page, $name apply to each item, and the other keys of the page stay', () {
        final page = {
          'items': [SelectedFieldsTest.noteData],
          'page': {'next': 'c1'},
        };
        expect(selection.keep(page), {
          'items': [
            {'title': 'Milk'},
          ],
          'page': {'next': 'c1'},
        });
      });
    }
  });

  group('the tag of a selection', () {
    const title = SelectedFields(['title']);
    const withoutPrice = SelectedFields([], excluded: ['price']);

    test('is the same for the same paths', () {
      expect(title.etag('"n1.1"'), title.etag('"n1.1"'));
    });

    test('is other for other paths, and other than the tag of the resource', () {
      expect(title.etag('"n1.1"'), isNot(const SelectedFields(['price']).etag('"n1.1"')));
      expect(title.etag('"n1.1"'), isNot('"n1.1"'));
    });

    test('stays weak for a weak tag', () {
      expect(title.etag('W/"n1.1"'), startsWith('W/"'));
    });

    test('is the tag of the resource for SelectedFields.all', () {
      expect(SelectedFields.all.etag('"n1.1"'), '"n1.1"');
    });

    test('of an excluded path is other than the tag of the resource and of the included path', () {
      expect(withoutPrice.etag('"n1.1"'), isNot('"n1.1"'));
      expect(withoutPrice.etag('"n1.1"'), isNot(const SelectedFields(['price']).etag('"n1.1"')));
    });

    test('of included and excluded paths is other than the tag of the included paths only', () {
      expect(const SelectedFields(['title'], excluded: ['price']).etag('"n1.1"'), isNot(title.etag('"n1.1"')));
    });
  });

  test('toString shows an excluded path with a -', () {
    expect(const SelectedFields([], excluded: ['price']).toString(), 'SelectedFields(-price)');
  });

  group('the engine', () {
    test('keeps only the selected fields, and gives the tag of the selection', () async {
      final response = await app.send(MkRequest.get('/notes/n1?fields=title,price.amount'));
      expect(response.status, 200);
      expect(response.data, {
        'title': 'Milk',
        'price': {'amount': '1.50'},
      });
      expect(response.headers.first('etag'), const SelectedFields(['title', 'price.amount']).etag('"n1.1"'));
    });

    test('a request with the tag of the selection gets 304', () async {
      final etag = const SelectedFields(['title']).etag('"n1.1"');
      final response = await app.send(MkRequest.get('/notes/n1?fields=title').header('if-none-match', etag));
      expect(response.status, 304);
    });

    test('with no selection, the response is whole, with the tag of the resource', () async {
      final response = await app.send(MkRequest.get('/notes/n1?fields='));
      expect(response.data, SelectedFieldsTest.noteData);
      expect(response.headers.first('etag'), '"n1.1"');
    });

    test('a - before a path removes it, and the response gets the tag of the selection', () async {
      final response = await app.send(MkRequest.get('/notes/n1?fields=-tags.name,-price.amount'));
      expect(response.data, {
        'id': 'n1',
        'title': 'Milk',
        'price': {'currency': 'NZD'},
        'tags': [
          {'colour': 'red'},
          {'colour': 'blue'},
        ],
      });
      expect(
        response.headers.first('etag'),
        const SelectedFields([], excluded: ['tags.name', 'price.amount']).etag('"n1.1"'),
      );
    });

    test('an excluded path that the endpoint does not allow gives 400', () async {
      final response = await app.send(MkRequest.get('/notes/n1?fields=-id'));
      expect(response.status, 400);
    });

    test('a path that the endpoint does not allow gives 400 with an issue at /query/fields', () async {
      final response = await app.send(MkRequest.get('/notes/n1?fields=title,cost'));
      expect(response.status, 400);
      expect(response.issues!.map((issue) => (issue.code, issue.at.pointer)), [
        ('cadence.field_not_selectable', '/query/fields'),
      ]);
    });

    test('in a page, each item keeps the selected fields, and the page keeps its cursors', () async {
      final response = await app.send(MkRequest.get('/notes?fields=title'));
      expect(response.status, 200);
      final page = response.data! as Map<String, Object?>;
      expect(page['items'], [
        {'title': 'Milk'},
        {'title': 'Milk'},
      ]);
      expect((page['page']! as Map<String, Object?>)['next'], isA<String>());
    });
  });

  test('an endpoint that allows fields implies FieldNotSelectable', () {
    final routes = app.app.routes;
    expect(routes.firstOrNull?.endpoint.impliedIssues, contains(FieldNotSelectable.info));
  });
}
