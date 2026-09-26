/// The options of a unit of work: its scope, its isolation, its read-only mode and its time limit.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// When the engine begins a work, and how long the work stays open.
enum WorkScope {
  /// One work for each request. The work begins before the authentication, and closes in the settle step. This is
  /// the default.
  request,

  /// No work. The engine does not begin, commit or roll back a work for the request.
  ///
  /// The route factory gets the dependencies from the `unbound` function of the unit of work. Their stores can
  /// open their own transactions, for example for a long export. The commit policy still decides if the recorded
  /// effects go out.
  none,

  /// One work for each attempt of a job. Only jobs use this scope. `App.build` refuses it on a route.
  attempt,
}

/// The isolation level of the transaction of a work.
///
/// cadence does not know the database. The `begin` function of the unit of work gives the level to the database.
enum Isolation {
  /// Each statement sees the data that was committed before the statement started.
  readCommitted,

  /// Each statement sees the data that was committed before the transaction started.
  repeatableRead,

  /// The transactions give the same result as one after the other. The database can refuse a commit.
  serializable,
}

/// The options of the work of a request.
///
/// Give the options of the app with `App.build(workDefaults:)`, and the options of one route with
/// `Route.of(work:)`. Each option that is `null` comes from the next level:
///
/// 1. The options of the route.
/// 2. The options of the app.
/// 3. The defaults of the engine: the scope [WorkScope.request], and `readOnly: true` for `GET`, `HEAD` and `QUERY`.
///
/// ```dart
/// Route.of(createRefund, CreateRefundHandler.fromDeps, work: const WorkOptions(isolation: Isolation.serializable));
/// ```
final class WorkOptions {
  /// Makes the options. Each option that you do not give comes from the next level.
  const WorkOptions({this.scope, this.isolation, this.readOnly, this.timeout});

  /// When the engine begins the work, or `null` for the next level.
  final WorkScope? scope;

  /// The isolation level of the transaction, or `null` for the next level. If no level gives it, the database
  /// uses its default.
  final Isolation? isolation;

  /// Whether the work refuses writes, or `null` for the next level.
  ///
  /// The database refuses a write in a read-only work. The response is then a `500`, which a test finds.
  final bool? readOnly;

  /// The time limit of the statements of the work, or `null` for the next level.
  ///
  /// The engine makes the limit shorter if the deadline of the request comes first.
  final Duration? timeout;

  /// Returns these options, with each `null` option from [defaults].
  WorkOptions over(WorkOptions defaults) => WorkOptions(
    scope: scope ?? defaults.scope,
    isolation: isolation ?? defaults.isolation,
    readOnly: readOnly ?? defaults.readOnly,
    timeout: timeout ?? defaults.timeout,
  );

  /// Returns the options that the engine gives to `UnitOfWork.begin` for a request.
  ///
  /// The [route] options come first, then the [app] options, then the defaults of the engine for the [method]. If
  /// the request has a [deadline], the timeout is the time until the deadline at most. The time is [now].
  static WorkOptions resolve({
    required WorkOptions? route,
    required WorkOptions app,
    required HttpMethod method,
    DateTime? deadline,
    required DateTime now,
  }) {
    final options = (route ?? const WorkOptions()).over(app);
    final left = deadline?.difference(now);
    return WorkOptions(
      scope: options.scope ?? WorkScope.request,
      isolation: options.isolation,
      readOnly: options.readOnly ?? const {HttpMethod.get, HttpMethod.head, HttpMethod.query}.contains(method),
      timeout: switch ((options.timeout, left)) {
        (_, final left?) when left.isNegative => Duration.zero,
        (final timeout?, final left?) => timeout < left ? timeout : left,
        (final timeout, final left) => timeout ?? left,
      },
    );
  }

  /// The options as Data, for the trace. The keys of `null` options are not in the map.
  Map<String, Object?> toData() => {
    'scope': ?scope?.name,
    'isolation': ?isolation?.name,
    'readOnly': ?readOnly,
    'timeoutMs': ?timeout?.inMilliseconds,
  };

  @override
  bool operator ==(Object other) =>
      other is WorkOptions &&
      other.scope == scope &&
      other.isolation == isolation &&
      other.readOnly == readOnly &&
      other.timeout == timeout;

  @override
  int get hashCode => Object.hash(scope, isolation, readOnly, timeout);

  @override
  String toString() => 'WorkOptions(${toData()})';
}
