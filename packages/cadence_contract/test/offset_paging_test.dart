import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

enum StaffSort { name }

const paging = Paging<StaffSort>.offset(
  sorts: StaffSort.values,
  defaultSort: 'name',
  tieBreaker: 'id',
  limit: 50,
  maxLimit: 200,
  maxOffset: 1000,
);

final listStaff = RequestContract<PageRequest<StaffSort>>(
  name: 'IncomingListStaff',
  read: (r) {
    r.rejectUnknownQuery();
    final page = r.page(paging);
    return r.build(() => page());
  },
);

/// A verifier that gives a cursor with the keys in its text, as JSON numbers with a comma between them.
final class FakeVerifier implements CursorVerifier {
  @override
  Checked<Cursor> verify(String text, {required String query}) => Pass(
    Cursor(
      direction: PageDirection.forward,
      keys: [for (final key in text.split(',')) int.tryParse(key) ?? key],
      text: text,
    ),
  );
}

Checked<PageRequest<StaffSort>> parse(Map<String, List<String>> query) => listStaff.parse(
  RequestParts(query: query),
  policy: ContractPolicy(cursors: FakeVerifier()),
);

/// The code and the pointer of each issue of [query].
List<(String, String?)> issuesOf(Map<String, List<String>> query) => [
  for (final issue in parse(query).issuesOrNull!) (issue.code, issue.pointer),
];

void main() {
  test('with no offset, the offset is 0, and the page has the maximum offset', () {
    final page = parse({}).valueOrNull!;
    expect((page.limit, page.offset, page.maxOffset, page.cursor), (50, 0, 1000, null));
    expect('$page', 'PageRequest(limit: 50, sort: name, offset: 0)');
  });

  test('reads offset from the query, and refuses an offset over maxOffset', () {
    expect(
      parse({
        'offset': ['100'],
      }).valueOrNull!.offset,
      100,
    );
    expect(
      issuesOf({
        'offset': ['1001'],
      }),
      [('cadence.too_large', '/query/offset')],
    );
    expect(
      issuesOf({
        'offset': ['-1'],
      }),
      [('cadence.too_small', '/query/offset')],
    );
  });

  test('reads the offset from the cursor', () {
    expect(
      parse({
        'cursor': ['150'],
      }).valueOrNull!.offset,
      150,
    );
  });

  test('a cursor with no offset in range is InvalidCursor, and a cursor with offset is Inconsistent', () {
    expect(
      issuesOf({
        'cursor': ['2000'],
      }),
      [('cadence.invalid_cursor', '/query/cursor')],
    );
    expect(
      issuesOf({
        'cursor': ['a'],
      }),
      [('cadence.invalid_cursor', '/query/cursor')],
    );
    expect(
      issuesOf({
        'cursor': ['50'],
        'offset': ['10'],
      }),
      [('cadence.inconsistent', '/query/offset')],
    );
  });

  test('cursor paging does not accept offset', () {
    final cursorOnly = RequestContract<PageRequest<StaffSort>>(
      name: 'IncomingListStaff',
      read: (r) {
        r.rejectUnknownQuery();
        final page = r.page(const Paging.cursor(sorts: StaffSort.values, defaultSort: 'name', tieBreaker: 'id'));
        return r.build(() => page());
      },
    );
    final issues = cursorOnly
        .parse(
          const RequestParts(
            query: {
              'offset': ['5'],
            },
          ),
        )
        .issuesOrNull!;
    expect(issues.single.code, 'cadence.unknown_field');
  });

  test('the description has offset with its maximum', () {
    final query = listStaff.describe().children['query']!.children;
    expect(query['offset']!.constraints, containsPair('maximum', 1000));
    expect(query['sort']!.constraints, containsPair('maxOffset', 1000));
  });

  group('Page.offset', () {
    const request = PageRequest<StaffSort>(limit: 50, sort: [], offset: 100, maxOffset: 1000);

    test('has the next offset if there are more items, and the previous offset', () {
      final page = Page.offset(items: const ['a'], request: request, hasMore: true);
      expect(
        [page.next, page.prev],
        [
          [150],
          [50],
        ],
      );
      expect(Page.offset(items: const ['a'], request: request, hasMore: false).next, isNull);
    });

    test('the previous offset is not less than 0, and the first page has no previous page', () {
      const near = PageRequest<StaffSort>(limit: 50, sort: [], offset: 20, maxOffset: 1000);
      expect(Page.offset(items: const ['a'], request: near, hasMore: false).prev, [0]);
      const first = PageRequest<StaffSort>(limit: 50, sort: [], offset: 0, maxOffset: 1000);
      expect(Page.offset(items: const ['a'], request: first, hasMore: false).prev, isNull);
    });

    test('has no next page after maxOffset', () {
      const last = PageRequest<StaffSort>(limit: 50, sort: [], offset: 960, maxOffset: 1000);
      expect(Page.offset(items: const ['a'], request: last, hasMore: true).next, isNull);
    });
  });

  test('OutgoingPage has the offset in the Data only for offset paging', () {
    final contract = OutgoingPage.of(const Contract<String>(name: 'OutgoingName', schema: TextRule(), toData: _text));
    expect(
      (contract.encode(const OutgoingPage(items: [], limit: 50, offset: 100)).valueOrNull! as Map)['page'],
      {'limit': 50, 'offset': 100, 'next': null, 'prev': null},
    );
    expect(
      contract
          .parse(contract.encode(const OutgoingPage(items: [], limit: 50, offset: 7)).valueOrNull)
          .valueOrNull!
          .offset,
      7,
    );
  });
}

Object? _text(String value) => value;
