/// Mode A of dart_frog: a file route of dart_frog sends its requests to some routes of the cadence app.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart' as cadence;
import 'package:cadence_contract/cadence_contract.dart' as contract;
import 'package:dart_frog/dart_frog.dart';

import 'cadence_app.dart';
import 'cadence_provider.dart';

/// The app of only the routes of one file route, for each map of routes.
final _onlyApps = Expando<(cadence.App<Object?, Object?>, contract.Checked<cadence.App<Object?, Object?>>)>();

/// Sends the request of a file route to the [routes] of the app that `cadenceProvider` built.
///
/// ```dart
/// // routes/products/[productId].dart
/// Future<Response> onRequest(RequestContext context, String productId) => cadenceFrog(
///   context,
///   routes: {HttpMethod.get: [GetProductHandler.route], HttpMethod.delete: [DeleteProductHandler.route]},
///   pathParameters: {'productId': productId},
/// );
/// ```
///
/// The keys of [routes] are the methods of dart_frog. Each list has the routes of its method, for example two
/// versions of one endpoint. The app must have each route. The engine sees only these routes:
///
/// - A method that [routes] does not have gets `405` with `Allow`.
/// - The engine picks the route of the version of the request.
///
/// The [pathParameters] are the values that dart_frog found in the path of the file. The request has the source
/// `dart_frog`.
///
/// If the app has no route of [routes], or a route is not under its own method, each request gets `500` with a
/// problem that shows no detail. The issues go to the standard error one time. A `const` map of routes makes sure
/// that the function checks the routes one time only. Do not call this function from a route that
/// `cadenceProvider` does not wrap. Then dart_frog has no `ProvidedApp`, and `context.read` throws.
Future<Response> cadenceFrog(
  RequestContext context, {
  required Map<HttpMethod, List<cadence.Route<Object?, Object?>>> routes,
  Map<String, String> pathParameters = const {},
}) async {
  final provided = context.read<ProvidedApp>();
  var cached = _onlyApps[routes];
  if (cached == null || !identical(cached.$1, provided.app)) {
    cached = (provided.app, _only(provided.app, routes));
    _onlyApps[routes] = cached;
    if (cached.$2 case contract.Fail(:final issues)) _writeIssues(issues);
  }
  return switch (cached.$2) {
    contract.Pass(value: final app) => serveWith(context, provided, app, pathParameters: pathParameters),
    contract.Fail() => Response(
      statusCode: 500,
      body: jsonEncode({'type': 'about:blank', 'title': 'Internal Server Error', 'status': 500}),
      headers: {'content-type': 'application/problem+json'},
    ),
  };
}

/// Gives the app of only the [routes]. Each route must be under its own method.
contract.Checked<cadence.App<Object?, Object?>> _only(
  cadence.App<Object?, Object?> app,
  Map<HttpMethod, List<cadence.Route<Object?, Object?>>> routes,
) {
  final wrong = <contract.Issue>[
    for (final MapEntry(key: method, value: list) in routes.entries)
      for (final route in list)
        if (route.endpoint.method.value != method.value)
          contract.Issue(
            const contract.Inconsistent(['method'], 'file_route_method'),
            at: const contract.IssuePath.from(contract.IssueSource.internal) / 'routes' / route.endpoint.name,
            hint: contract.Because(
              '${route.endpoint.name}: the file route gives it for ${method.value}, but its method is '
              '${route.endpoint.method.value}',
            ),
          ),
  ];
  final only = app.only([for (final list in routes.values) ...list]);
  final all = [...wrong, ...?only.issuesOrNull];
  return switch (contract.Issues.tryOf(all)) {
    final found? => contract.Fail(found),
    null => only,
  };
}

void _writeIssues(contract.Issues issues) {
  stderr.writeln(
    'A file route of dart_frog cannot serve its cadence routes, so it gives 500. Issues: ${issues.length}.',
  );
  for (final issue in issues) {
    stderr.writeln(
      [
        '  - ${issue.code}',
        if (issue.at.pointer.isNotEmpty) ' at ${issue.at.pointer}',
        if (issue.hint case contract.Because(:final reason)) ': $reason',
      ].join(),
    );
  }
}
