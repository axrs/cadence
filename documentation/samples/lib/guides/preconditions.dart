/// The samples of the guide to preconditions, ETags and caching.
library;

import 'dart:io' show HttpDate;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// A page of the wiki.
final class WikiPage {
  /// Makes the page.
  const WikiPage(this.slug, this.text, {required this.version, required this.updatedAt});

  /// The name of the page in the path, for example `home`.
  final String slug;

  /// The text.
  final String text;

  /// The version. Each change adds one.
  final int version;

  /// The time of the last change.
  final DateTime updatedAt;

  /// The contract of the response.
  static const contract = Contract<WikiPage>(name: 'WikiPage', schema: ObjectRule(_read), toData: _toData);

  static Checked<WikiPage> _read(ObjectReader f) {
    final slug = f.required('slug', const TextRule());
    final text = f.required('text', const TextRule());
    return f.build(() => WikiPage(slug(), text(), version: 0, updatedAt: DateTime.utc(2000)));
  }

  static Object? _toData(WikiPage page) => {'slug': page.slug, 'text': page.text};
}

/// The dependencies: the pages by slug, and the clock.
typedef WikiDeps = ({Map<String, WikiPage> pages, Clock clock});

/// A request to replace or make a page.
typedef IncomingPutPage = ({String slug, String text});

Checked<String> _readSlug(RequestReader r) {
  final slug = r.path('slug', const TextRule(minLength: 1, maxLength: 64));
  return r.build(() => slug());
}

Checked<IncomingPutPage> _readPut(RequestReader r) {
  final slug = r.path('slug', const TextRule(minLength: 1, maxLength: 64));
  final text = r.body(const ObjectRule<String>(_text));
  return r.build(() => (slug: slug(), text: text()));
}

Checked<String> _text(ObjectReader f) {
  final text = f.required('text', const TextRule(maxLength: 10000));
  return f.build(() => text());
}

// #docregion endpoints
/// `GET /pages/:slug`. The browser of the reader can keep the page for one minute.
const getPage = Endpoint<String>.get(
  '/pages/:slug',
  name: 'GetPage',
  incoming: RequestContract(name: 'IncomingGetPage', read: _readSlug),
  authentication: Authentication.none,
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
  incoming: RequestContract(name: 'IncomingPutPage', read: _readPut, body: BodyRule.required),
  authentication: Authentication.none,
  preconditions: Preconditions.none,
  responses: {
    200: ResponseSpec.of(WikiPage.contract, headers: {'etag', 'last-modified'}),
    201: ResponseSpec.of(WikiPage.contract, headers: {'etag', 'last-modified', 'location'}),
  },
  issues: {PreconditionFailed.info},
);
// #enddocregion endpoints

// #docregion validators
/// The validators of a page, for each handler of one page.
String _etag(WikiPage page) => '"${page.slug}.${page.version}"';
// #enddocregion validators

Headers _validators(WikiPage page) =>
    Headers.of({'etag': _etag(page), 'last-modified': HttpDate.format(page.updatedAt)});

// #docregion get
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
    null => Lookup.missing(NotFound('page', incoming)),
  };

  @override
  String etag(WikiPage resource) => _etag(resource);

  @override
  DateTime lastModified(WikiPage resource) => resource.updatedAt;

  @override
  Future<Reply> handleFound(String incoming, WikiPage resource, RequestContext ctx) async =>
      Reply.ok(WikiPage.contract.of(resource));
}
// #enddocregion get

// #docregion put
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
// #enddocregion put

/// The routes of the wiki.
const wikiRoutes = <Route<Object?, WikiDeps>>[
  Route<String, WikiDeps>.of(getPage, _get),
  Route<IncomingPutPage, WikiDeps>.of(putPage, PutPageHandler.new),
];

GetPageHandler _get(WikiDeps deps) => GetPageHandler(deps.pages);
