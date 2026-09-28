import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

const key = 'a-key-of-thirty-two-bytes-or-more';

enum TagSort { name }

typedef ListTags = ({PageRequest<TagSort> page, Filter<String>? prefix});

final tagFilter = FilterSet<Filter<String>?>('TagFilter', (f) {
  final name = f.field('name', const TextRule(), ops: {FilterOp.prefix});
  return f.build(name.call);
});

final listTags = Endpoint<ListTags>.get(
  '/tags',
  name: 'ListTags',
  incoming: RequestContract<ListTags>(
    name: 'IncomingListTags',
    read: (r) {
      final page = r.page(
        const Paging.cursor(sorts: TagSort.values, defaultSort: 'name', tieBreaker: 'name', limit: 2),
      );
      final prefix = r.filters(tagFilter);
      return r.build(() => (page: page(), prefix: prefix()));
    },
  ),
  authentication: Authentication.none,
  responses: {200: ResponseSpec.page(tag)},
);

const tag = Contract<String>(name: 'OutgoingTag', schema: TextRule(), toData: _toData);

Object? _toData(String value) => value;

const tags = ['a', 'b', 'c', 'd', 'e'];

/// Gives the tags after the keys of a forward cursor, and before the keys of a backward cursor.
final class ListHandler extends ActionHandler<ListTags> {
  const ListHandler({this.total});

  final int? total;

  @override
  Future<Reply> handle(ListTags incoming, RequestContext ctx) async {
    final page = incoming.page;
    final limit = page.limit;
    var start = 0;
    if (page.cursor case Cursor(:final direction, keys: [final String boundary])) {
      final at = tags.indexOf(boundary);
      start = direction == PageDirection.forward ? at + 1 : (at - limit).clamp(0, tags.length);
    }
    final end = (start + limit).clamp(0, tags.length);
    final items = tags.sublist(start, end);
    return Reply.page(
      tag,
      Page(
        items: items,
        request: page,
        next: end < tags.length ? [items.last] : null,
        prev: start > 0 ? [items.first] : null,
        total: total,
      ),
    );
  }
}

App<String, String> build({PagingPolicy paging = const PagingPolicy(keys: [key]), int? total}) =>
    App.build<String, String>(
      routes: [Route.of(listTags, (_) => ListHandler(total: total))],
      root: 'root',
      work: const UnitOfWork.none(reason: 'no store'),
      paging: paging,
      observability: Observability(logs: LogPolicy.json(write: (_) {})),
    ).valueOrNull!;

Future<RawResponse> send(App<String, String> app, String target) async {
  final handled = await app.handle(
    RawRequest(
      method: HttpMethod.get,
      uri: Uri.parse(target),
      headers: const Headers.empty(),
      body: RequestBody.empty(),
      meta: const RequestMeta(requestId: 'req_1', source: 'test'),
    ),
  );
  return handled.response;
}

Map<String, Object?> bodyOf(RawResponse response) =>
    jsonDecode(utf8.decode(response.body.bytes!)) as Map<String, Object?>;

/// The target of each relation in the `Link` header of [response].
Map<String, String> linksOf(RawResponse response) => {
  for (final match in RegExp(r'<([^>]*)>; rel="(\w+)"').allMatches(response.headers.first('link') ?? ''))
    match.group(2)!: match.group(1)!,
};

void main() {
  test('the first page has the items, a next cursor, no prev cursor and a next link', () async {
    final response = await send(build(), '/tags');
    expect(response.status, 200);
    final body = bodyOf(response);
    expect(body['items'], ['a', 'b']);
    final page = body['page']! as Map<String, Object?>;
    expect((page['limit'], page['prev'], page.containsKey('total')), (2, null, false));
    expect(page['next'], isA<String>());
    final links = linksOf(response);
    expect(links.keys, ['next']);
    expect(Uri.parse(links['next']!).queryParameters, {'cursor': page['next']});
  });

  test('the links go forward and back, and keep the sort and the filters', () async {
    final app = build();
    final first = await send(app, '/tags?sort=name&filter[name][prefix]=&limit=2');
    final next = Uri.parse(linksOf(first)['next']!);
    expect(next.path, '/tags');
    expect(next.queryParameters, containsPair('sort', 'name'));
    expect(next.queryParameters, containsPair('filter[name][prefix]', ''));
    expect(next.queryParameters, containsPair('limit', '2'));

    final second = await send(app, '$next');
    expect(second.status, 200);
    expect(bodyOf(second)['items'], ['c', 'd']);
    final third = await send(app, linksOf(second)['next']!);
    expect(bodyOf(third)['items'], ['e']);
    expect(linksOf(third).keys, ['prev'], reason: 'the last page has no next link');
    expect((bodyOf(third)['page']! as Map)['next'], isNull);

    final back = await send(app, linksOf(third)['prev']!);
    expect(bodyOf(back)['items'], ['c', 'd']);
  });

  test('a link with a different sort or filter is a cursor_mismatch', () async {
    final app = build();
    final next = Uri.parse(linksOf(await send(app, '/tags?filter[name][prefix]=a'))['next']!);
    final changed = next.replace(queryParameters: {...next.queryParameters, 'filter[name][prefix]': 'b'});
    final response = await send(app, '$changed');
    expect(response.status, 400);
    expect('${bodyOf(response)['issues']}', contains('cadence.cursor_mismatch'));
  });

  test('a page with a total has it in the body', () async {
    final page = bodyOf(await send(build(total: 5), '/tags'))['page']! as Map<String, Object?>;
    expect(page['total'], 5);
  });

  test('a single page has no link', () async {
    final response = await send(build(), '/tags?limit=10');
    expect((response.status, response.headers.first('link')), (200, null));
  });

  test('with no keys, a page with a next cursor is a 500', () async {
    final response = await send(build(paging: const PagingPolicy.none()), '/tags');
    expect(response.status, 500);
  });

  test('the encoder refuses a page that the engine did not sign', () {
    final encoded = ReplyEncoder(CodecRegistry(const [JsonCodec()], fallback: const JsonCodec())).encode(
      Reply.page(
        tag,
        const Page(
          items: ['a'],
          request: PageRequest<TagSort>(limit: 2, sort: []),
        ),
      ),
      accept: AcceptHeader.parse(null),
    );
    expect((encoded.response.status, encoded.issues?.single.code), (500, 'cadence.internal'));
  });
}
