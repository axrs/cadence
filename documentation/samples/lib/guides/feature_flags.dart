/// The samples of the guide to feature flags.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// The flags, the endpoints and the routes of the samples.
abstract final class FeatureFlags {
  // #docregion flags
  /// Turns the new search on. It is off by default.
  static const newSearch = FeatureFlag('new-search', false, description: 'Turns GET /search on.');

  /// The order of the results. The source can give `relevance`.
  static const ranking = FeatureFlag('ranking', 'newest');
  // #enddocregion flags

  // #docregion endpoint
  /// `GET /search`. If the flag `new-search` is off, the endpoint answers `404`.
  static const search = Endpoint.get(
    '/search',
    name: 'Search',
    incoming: RequestContract(name: 'IncomingSearch', read: _readNothing),
    authentication: .none,
    responses: {200: ResponseSpec.of(Results.contract)},
    flag: newSearch,
  );
  // #enddocregion endpoint

  /// The routes of the app.
  static final routes = [Route.of(search, (_) => const SearchHandler())];

  static Checked<int> _readNothing(RequestReader r) => r.build(() => 0);

  // #docregion source
  /// Gives the source of the flags for the root: the variables of the environment, read again each 30 seconds.
  ///
  /// `FLAG_NEW_SEARCH=on` turns the new search on.
  static RefreshedFlags sourceOf(Map<String, String> environment, Logger logger) =>
      .new(FlagSource.environment(environment), every: const Duration(seconds: 30), logger: logger);
  // #enddocregion source
}

/// The results of a search: the order of the results.
final class Results {
  /// Makes the results.
  const Results(this.order);

  /// The order of the results.
  final String order;

  /// The contract of the results.
  static const contract = Contract<Results>(name: 'Results', schema: ObjectRule(_read), toData: _toData);

  static Checked<Results> _read(ObjectReader f) {
    final order = f.required('order', const TextRule());
    return f.build(() => Results(order.value));
  }

  static Map<String, Object?> _toData(Results results) => {'order': results.order};

  @override
  String toString() => 'Results($order)';
}

// #docregion handler
/// The handler of `GET /search`. The flag `ranking` selects the order of the results.
final class SearchHandler extends ActionHandler<int> {
  /// Makes the handler.
  const SearchHandler();

  @override
  Future<Reply> handle(int incoming, RequestContext ctx) async {
    final order = ctx.flags.variant(FeatureFlags.ranking);
    return Reply.ok(Results.contract.of(Results(order)));
  }
}

// #enddocregion handler
