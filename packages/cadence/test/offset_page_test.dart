import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

const key = 'a-key-of-thirty-two-bytes-or-more';

enum NameSort { name }

const name = Contract<String>(name: 'OutgoingName', schema: TextRule(), toData: _toData);

Object? _toData(String value) => value;

const names = ['a', 'b', 'c', 'd', 'e'];

final listNames = Endpoint<PageRequest<NameSort>>.get(
  '/names',
  name: 'ListNames',
  incoming: RequestContract<PageRequest<NameSort>>(
    name: 'IncomingListNames',
    read: (r) {
      final page = r.page(
        const Paging.offset(sorts: NameSort.values, defaultSort: 'name', tieBreaker: 'name', limit: 2, maxOffset: 4),
      );
      return r.build(() => page.value);
    },
  ),
  authentication: .none,
  responses: {200: ResponseSpec.page(name)},
);

/// Gives the names from the offset of the request.
final class ListHandler extends ActionHandler<PageRequest<NameSort>> {
  const ListHandler();

  @override
  Future<Reply> handle(PageRequest<NameSort> incoming, RequestContext ctx) async {
    final start = incoming.offset!.clamp(0, names.length);
    final end = (start + incoming.limit).clamp(0, names.length);
    return Reply.page(
      name,
      Page.offset(items: names.sublist(start, end), request: incoming, hasMore: end < names.length, total: 5),
    );
  }
}

final app = App.build<String, String>(
  routes: [Route.of(listNames, (_) => const ListHandler())],
  root: 'root',
  work: const UnitOfWork.none(reason: 'no store'),
  paging: const PagingPolicy(keys: [key]),
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
).valueOrNull!;

Future<RawResponse> send(String target) async => (await app.handle(
  RawRequest(
    method: HttpMethod.get,
    uri: Uri.parse(target),
    headers: const Headers.empty(),
    body: RequestBody.empty(),
    meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
  ),
)).response;

Map<String, Object?> bodyOf(RawResponse response) =>
    jsonDecode(utf8.decode(response.body.bytes!)) as Map<String, Object?>;

/// The target of each relation in the `Link` header of [response].
Map<String, String> linksOf(RawResponse response) => {
  for (final match in RegExp(r'<([^>]*)>; rel="(\w+)"').allMatches(response.headers.first('link') ?? ''))
    match.group(2)!: match.group(1)!,
};

void main() {
  test('a page from an offset has the offset, and links with cursors and no offset', () async {
    final response = await send('/names?offset=2');
    expect(response.status, 200);
    final body = bodyOf(response);
    expect(body['items'], ['c', 'd']);
    final page = body['page']! as Map<String, Object?>;
    expect((page['limit'], page['offset'], page['total']), (2, 2, 5));
    final links = linksOf(response);
    expect(links.keys, ['next', 'prev']);
    expect(Uri.parse(links['next']!).queryParameters.keys, ['cursor']);
  });

  test('the next and prev links give the pages around the offset', () async {
    final middle = await send('/names?offset=2');
    final next = await send(linksOf(middle)['next']!);
    expect(bodyOf(next)['items'], ['e']);
    expect((bodyOf(next)['page']! as Map)['offset'], 4);
    expect(linksOf(next).keys, ['prev']);
    final prev = await send(linksOf(middle)['prev']!);
    expect(bodyOf(prev)['items'], ['a', 'b']);
    expect(linksOf(prev).keys, ['next']);
  });

  test('an offset over maxOffset is 422 at /query/offset', () async {
    final response = await send('/names?offset=5');
    expect(response.status, 422);
    expect('${bodyOf(response)['issues']}', contains('/query/offset'));
  });

  test('a route with offset paging implies the cursor issues', () {
    expect(listNames.paging?.sorts, ['name']);
    expect(listNames.impliedIssues, contains(InvalidCursor.info));
  });
}
