# Preconditions, ETags and caching

Let clients keep responses, ask again only when a resource changed, and change a resource without losing the
change of another client. This page describes cadence 0.1, a pre-release.

## When to use it

| Task | Use |
|---|---|
| A client keeps a response for a time | `Endpoint.cache`: a `CachePolicy` |
| A client asks again and gets 304 if nothing changed | `etag` and `lastModified` on a `ResourceHandler` |
| Two clients change the same resource, and one change must not hide the other | `If-Match`, and `Endpoint.preconditions` |
| A `PUT` makes a resource only if it is not there | `If-None-Match: *`, and `handleMissing` |

The engine does all the comparisons of RFC 9110. The handler only gives the validators of the resource.

## Setup

Use a `ResourceHandler` for an endpoint of one resource. Give the entity tag and the time of the last change:

<!-- sample: ../samples/lib/guides/preconditions.dart#get -->
```dart
/// Gives one page. The engine compares `If-None-Match` and `If-Modified-Since` with [etag] and [lastModified],
/// and gives `304` if the client has the current page. Then [handleFound] does not run.
final class GetPageHandler extends ResourceHandler<String, WikiPage> {
  /// Makes the handler with the [pages].
  const GetPageHandler(this.pages);

  /// The pages, by slug.
  final Map<String, WikiPage> pages;

  @override
  Future<Lookup<WikiPage>> load(String incoming, RequestContext ctx) async => switch (pages[incoming]) {
    final page? => Lookup.found(page),
    null => Lookup.missing(kind: NotFound('page', id: incoming)),
  };

  @override
  String etag(WikiPage resource) => _etag(resource);

  @override
  DateTime lastModified(WikiPage resource) => resource.updatedAt;

  @override
  Future<Reply> handleFound(String incoming, WikiPage resource, RequestContext ctx) async =>
      Reply.ok(WikiPage.contract.of(resource));
}
```

Change the tag each time that the representation changes. The version of the row is a good tag:

<!-- sample: ../samples/lib/guides/preconditions.dart#validators -->
```dart
/// The validators of a page, for each handler of one page.
String _etag(WikiPage page) => '"${page.slug}.${page.version}"';
```

Document the headers, the 304 and the cache rule on the endpoint. A strict test fails for a status that the
endpoint does not document:

<!-- sample: ../samples/lib/guides/preconditions.dart#endpoints -->
```dart
/// `GET /pages/:slug`. The browser of the reader can keep the page for one minute.
const getPage = Endpoint<String>.get(
  '/pages/:slug',
  name: 'GetPage',
  incoming: RequestContract(name: 'IncomingGetPage', read: _readSlug),
  authentication: .none,
  cache: CachePolicy.private(maxAge: Duration(minutes: 1)),
  responses: {
    200: ResponseSpec.of(WikiPage.contract, headers: {'etag', 'last-modified'}),
    304: ResponseSpec.empty(headers: {'etag', 'last-modified'}),
  },
  issues: {NotFound.info},
);

/// `PUT /pages/:slug`. Makes the page, or replaces it.
///
/// The client chooses with a header. `If-Match` replaces only the version that it read. `If-None-Match: *` makes
/// the page only if it is not there.
const putPage = Endpoint<IncomingPutPage>.put(
  '/pages/:slug',
  name: 'PutPage',
  incoming: RequestContract(name: 'IncomingPutPage', read: _readPut, body: .required),
  authentication: .none,
  preconditions: .none,
  responses: {
    200: ResponseSpec.of(WikiPage.contract, headers: {'etag', 'last-modified'}),
    201: ResponseSpec.of(WikiPage.contract, headers: {'etag', 'last-modified', 'location'}),
  },
  issues: {PreconditionFailed.info},
);
```

The engine adds `ETag` and `Last-Modified` to a success of `handleFound`, from the resource that `load` found. A
handler that changes the resource gives the new values in its reply, as `PutPageHandler` does:

<!-- sample: ../samples/lib/guides/preconditions.dart#put -->
```dart
/// Replaces a page, or makes it.
///
/// [load] gives `Lookup.missing()` with no kind, so the engine calls [handleMissing] for a page that is not there.
final class PutPageHandler extends ResourceHandler<IncomingPutPage, WikiPage> {
  /// Makes the handler.
  const PutPageHandler(this.deps);

  /// The pages and the clock.
  final WikiDeps deps;

  @override
  Future<Lookup<WikiPage>> load(IncomingPutPage incoming, RequestContext ctx) async =>
      switch (deps.pages[incoming.slug]) {
        final page? => Lookup.found(page),
        null => const Lookup.missing(),
      };

  @override
  String etag(WikiPage resource) => _etag(resource);

  @override
  DateTime lastModified(WikiPage resource) => resource.updatedAt;

  /// Replaces the page. The engine checked `If-Match` before this method, so the page did not change after the
  /// client read it.
  @override
  Future<Reply> handleFound(IncomingPutPage incoming, WikiPage resource, RequestContext ctx) async {
    final page = _save(incoming, version: resource.version + 1);
    return Reply.ok(WikiPage.contract.of(page), headers: _validators(page));
  }

  @override
  Future<Reply> handleMissing(IncomingPutPage incoming, RequestContext ctx) async {
    final page = _save(incoming, version: 1);
    return Reply.created(
      WikiPage.contract.of(page),
      location: Uri.parse('/pages/${page.slug}'),
      headers: _validators(page),
    );
  }

  WikiPage _save(IncomingPutPage incoming, {required int version}) =>
      deps.pages[incoming.slug] = WikiPage(incoming.slug, incoming.text, version: version, updatedAt: deps.clock.now());
}
```

## What the engine compares

The engine checks the headers after `ensureAuthorizedFor` and before `handleFound`, in this order:

| Header | Rule | If it fails |
|---|---|---|
| `If-Match` | `*` matches a resource that is there. Else one tag must match `etag`, with the strong comparison | 412 |
| `If-Unmodified-Since` | Only without `If-Match`. Fails if the resource changed after the date | 412 |
| `If-None-Match` | `*` matches a resource that is there. Else one tag must match `etag`, with the weak comparison | 304 for `GET` and `HEAD`, else 412 |
| `If-Modified-Since` | Only for `GET` and `HEAD`, without `If-None-Match`. Matches if the resource did not change after the date | 304 |

A 304 has no body, and has the `ETag`, the `Last-Modified` and the `Cache-Control` of the 200. `handleFound` does
not run. A weak tag, `W/"…"`, never matches `If-Match`. A resource that is not there fails each `If-Match`, also
`*`. A `Lookup.missing(kind)` gives its 404 and ignores the headers.

## Options

| Option | Values | Default | What it does |
|---|---|---|---|
| `preconditions` | `Preconditions.none`, `ifMatchRequired`, `ifMatchOrUnmodifiedSinceRequired` | `ifMatchRequired` for `PUT`, else `none` | A request without the header gets 428 |
| `cache` | `CachePolicy.none`, `CachePolicy.private(maxAge:)`, `CachePolicy.public(maxAge:, staleWhileRevalidate:)` | `none` | The `Cache-Control` of each 2xx and 304 |
| `etag(resource)` | A full tag with quotes, or `null` | `null` | The `ETag`, and the value for `If-Match` and `If-None-Match` |
| `lastModified(resource)` | A time, or `null` | `null` | `Last-Modified`, in whole seconds |
| `handleMissing` | A reply | 404 | The reply when `load` gives `Lookup.missing()` with no kind |

Give `preconditions` only to an endpoint with a `ResourceHandler`. An `ActionHandler` has no current representation,
so the engine cannot compare `If-Match`, and a precondition would protect nothing. Thus the engine answers such a
request with `500`, and `App.build` fails for a `Route.handle` route with preconditions. A `PUT` gets
`ifMatchRequired` by default, so give a `PUT` action `preconditions: Preconditions.none`.

With `CachePolicy.none`, the engine sends `Cache-Control: no-store` to an authenticated caller. `App.build` fails
for `CachePolicy.public` on an endpoint that requires authentication, because a shared cache would give one
caller's response to another.

The sample sets `preconditions: Preconditions.none` because its `PUT` also makes pages: a required `If-Match` would
refuse the first `PUT` with 428. Keep the default for an endpoint that only changes a resource, as
[step 5 of the tutorial](../tutorial/step-05.md) does.

## Issues and statuses

| Issue | Status | When |
|---|---|---|
| — | 304 | `If-None-Match` or `If-Modified-Since` matched on `GET` or `HEAD` |
| `cadence.precondition_failed` | 412 | A precondition failed. The pointer is the header, for example `/header/if-match` |
| `cadence.precondition_required` | 428 | `preconditions` requires a header, and the request has none |

## Tests

<!-- sample: ../samples/test/preconditions_test.dart#test -->
```dart
void main() {
  final created = DateTime.utc(2026, 12, 1, 9);
  late MkApp<WikiDeps> app;

  setUp(() {
    final home = WikiPage('home', 'Welcome', version: 1, updatedAt: created);
    app = MkApp(
      routes: wikiRoutes,
      deps: (pages: {'home': home}, clock: MkClock(DateTime.utc(2026, 12, 9))),
      work: const UnitOfWork.none(reason: 'the pages are in memory'),
    );
  });

  MkRequest put(String slug, String text) => MkRequest(HttpMethod.put, '/pages/$slug', data: {'text': text});

  test('a GET gives the validators and the cache rule, and a GET again with them gives 304', () async {
    final res = await app.send(MkRequest.get('/pages/home'));
    expect(res, hasHeader('etag', ['"home.1"']));
    expect(res, hasHeader('last-modified', [formatHttpDate(created)]));
    expect(res, hasHeader('cache-control', ['private, max-age=60']));
    expect(await app.send(MkRequest.get('/pages/home').header('if-none-match', '"home.1"')), hasStatus(304));
    final since = MkRequest.get('/pages/home').header('if-modified-since', formatHttpDate(created));
    expect(await app.send(since), hasStatus(304));
  });

  test('a PUT with the current ETag replaces the page, and a PUT with an old ETag gets 412', () async {
    expect(await app.send(put('home', 'Hello').ifMatch('"home.1"')), hasHeader('etag', ['"home.2"']));
    final stale = await app.send(put('home', 'Hi').ifMatch('"home.1"'));
    expect(stale, allOf(hasProblem(status: 412), hasIssue(code: 'cadence.precondition_failed')));
  });

  test('If-None-Match: * makes a page only if it is not there', () async {
    expect(await app.send(put('faq', 'Questions').header('if-none-match', '*')), hasStatus(201));
    expect(await app.send(put('faq', 'Again').header('if-none-match', '*')), hasProblem(status: 412));
  });
}
```

`MkRequest` has `.ifMatch(tag)` and `.header(name, value)` for the other headers.

## Limits

- An `ActionHandler` has no validators. Use a `ResourceHandler` for each endpoint of one resource.
- The engine compares the headers with the resource that `load` read. If the store changes the resource between
  `load` and the write, only the store can see it. Check the version in the `UPDATE`, as the stores of
  [step 5](../tutorial/step-05.md) do.
- cadence is not a cache. It sends the rules; the browser, the CDN or a proxy keeps the responses.
- A list endpoint has no `ETag` by default.

