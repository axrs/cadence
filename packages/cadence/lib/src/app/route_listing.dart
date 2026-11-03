/// The listing of the routes of an app: what `App.describe` gives.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// One route in a [RouteListing].
final class RouteEntry {
  /// Makes the entry of a route.
  const RouteEntry({
    required this.method,
    required this.path,
    required this.endpoint,
    required this.authentication,
    this.scopes = const {},
    this.idempotency = IdempotencyMode.none,
    this.idempotencyReason,
    this.noWork = false,
    this.streams = false,
    this.timeouts = Timeouts.none,
    this.flag,
  });

  /// Makes the entry from the declaration of [endpoint].
  ///
  /// If [noWork] is `true`, the route has the scope `WorkScope.none`.
  factory RouteEntry.of(Endpoint<Object?> endpoint, {bool noWork = false}) => RouteEntry(
    method: endpoint.method,
    path: endpoint.routeKey.substring(endpoint.method.value.length + 1),
    endpoint: endpoint.name,
    authentication: endpoint.authentication,
    scopes: endpoint.access.scopes,
    idempotency: endpoint.idempotency.mode,
    idempotencyReason: endpoint.idempotency.reason,
    noWork: noWork,
    streams: endpoint.responses.values.any((spec) => spec.streams),
    timeouts: endpoint.timeouts,
    flag: endpoint.flag?.name,
  );

  /// The method of the route.
  final HttpMethod method;

  /// The path of the route, with each parameter in braces, for example `/products/{productId}`.
  final String path;

  /// The name of the endpoint.
  final String endpoint;

  /// Whether the route needs an authenticated caller.
  final Authentication authentication;

  /// The scopes that the caller must have.
  final Set<String> scopes;

  /// How the route uses idempotency keys.
  final IdempotencyMode idempotency;

  /// The reason for `IdempotencyMode.notApplicable`, or `null`.
  final String? idempotencyReason;

  /// Whether the route runs with no unit of work (`WorkScope.none`).
  final bool noWork;

  /// Whether a response of the route is a stream, for example NDJSON or CSV.
  final bool streams;

  /// The time limits that the endpoint gives. A `null` field uses the limit of the app.
  final Timeouts timeouts;

  /// The name of the feature flag that turns the route on, or `null`.
  final String? flag;

  /// Whether an anonymous caller can call the route.
  bool get anonymous => authentication != .required;

  /// The entry as Data, for a tool or a JSON log.
  Map<String, Object?> toData() => {
    'method': method.value,
    'path': path,
    'endpoint': endpoint,
    'authentication': authentication.name,
    'scopes': [...scopes],
    'idempotency': idempotency.name,
    'idempotencyReason': ?idempotencyReason,
    if (noWork) 'work': 'none',
    if (streams) 'stream': true,
    if (!timeouts.isNone) 'timeouts': timeouts.toData(),
    'flag': ?flag,
  };

  /// The cells of the entry in the table of [RouteListing.toString].
  List<String> get _cells => [
    method.value,
    path,
    endpoint,
    authentication.name,
    if (scopes.isEmpty) '-' else scopes.join(' '),
    switch (idempotency) {
      .none => '-',
      .notApplicable => idempotencyReason == null ? 'not applicable' : 'not applicable: $idempotencyReason',
      final mode => mode.name,
    },
  ];
}

/// What an app has: each route with its declarations, and the warnings of the startup checks.
///
/// The app writes the listing to the start log, and the `cadence routes` command shows it. Then a person can see each
/// declaration and each way out in a review. A later feature adds its own columns, for example the versions or the
/// rate limits.
final class RouteListing {
  /// Makes the listing of the [routes] and the [warnings].
  RouteListing(List<RouteEntry> routes, {List<Issue> warnings = const []})
    : routes = List.unmodifiable(routes),
      warnings = List.unmodifiable(warnings);

  /// The routes, in the sequence of the app.
  final List<RouteEntry> routes;

  /// The warnings of the startup checks.
  final List<Issue> warnings;

  /// The routes that an anonymous caller can call. The start log shows them in a separate list.
  List<RouteEntry> get anonymous => [
    for (final route in routes)
      if (route.anonymous) route,
  ];

  /// The listing as Data, for a tool or a JSON log.
  Map<String, Object?> toData() => {
    'routes': [for (final route in routes) route.toData()],
    'warnings': [
      for (final warning in warnings)
        {
          'code': warning.code,
          'at': warning.at.pointer,
          if (warning.hint case Because(:final reason)) 'reason': reason,
        },
    ],
  };

  /// The routes that run with no unit of work. The start log shows them in a separate list.
  List<RouteEntry> get noWork => [
    for (final route in routes)
      if (route.noWork) route,
  ];

  /// The routes with a streamed response. A runtime that buffers each response, for example a buffered Lambda
  /// integration, reads such a stream into memory.
  List<RouteEntry> get streaming => [
    for (final route in routes)
      if (route.streams) route,
  ];

  /// Gives a copy of this listing with the [more] warnings after the warnings of this listing.
  ///
  /// A runtime uses it to add its own warnings, for example for the streaming routes that it buffers.
  RouteListing withWarnings(List<Issue> more) => .new(routes, warnings: [...warnings, ...more]);

  /// The listing as text: a table of the routes, then the anonymous routes, the routes with no work, the
  /// streaming routes, and the warnings.
  @override
  String toString() {
    final rows = [
      const ['METHOD', 'PATH', 'ENDPOINT', 'AUTH', 'SCOPES', 'IDEMPOTENCY'],
      for (final route in routes) route._cells,
    ];
    final widths = [
      for (var column = 0; column < rows.first.length; column++)
        // The list has a fixed length, so the index is always in the range.
        // ignore: avoid-unsafe-collection-methods
        rows.map((row) => row[column].length).reduce((a, b) => a > b ? a : b),
    ];
    final lines = [
      for (final row in rows)
        [
          // The list has a fixed length, so the index is always in the range.
          // ignore: avoid-unsafe-collection-methods
          for (var column = 0; column < row.length; column++) row[column].padRight(widths[column]),
        ].join('  ').trimRight(),
    ];
    final open = anonymous;
    if (open.isNotEmpty) {
      lines
        ..add('')
        ..add('Anonymous routes:')
        ..addAll([for (final route in open) '  ${route.method.value} ${route.path} (${route.authentication.name})']);
    }
    final unbound = noWork;
    if (unbound.isNotEmpty) {
      lines
        ..add('')
        ..add('Routes with no unit of work:')
        ..addAll([for (final route in unbound) '  ${route.method.value} ${route.path} (work: none)']);
    }
    final streamed = streaming;
    if (streamed.isNotEmpty) {
      lines
        ..add('')
        ..add('Streaming routes:')
        ..addAll([for (final route in streamed) '  ${route.method.value} ${route.path}']);
    }
    final flagged = [
      for (final route in routes)
        if (route.flag case final flag?) '  ${route.method.value} ${route.path} (flag: $flag)',
    ];
    if (flagged.isNotEmpty) {
      lines
        ..add('')
        ..add('Routes behind a feature flag:')
        ..addAll(flagged);
    }
    if (warnings.isNotEmpty) {
      lines
        ..add('')
        ..add('Warnings:')
        ..addAll([
          for (final warning in warnings)
            '  ${warning.code} ${warning.at.pointer}${switch (warning.hint) {
              Because(:final reason) => ': $reason',
              DidYouMean() || Expected() || AllowedValues() || AvailableIn() || RetryAfter() || null => '',
            }}',
        ]);
    }
    return lines.join('\n');
  }
}
