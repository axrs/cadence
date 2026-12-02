/// The rate limit store of DynamoDB.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'dynamo_attributes.dart';
import 'dynamo_db_client.dart';
import 'dynamo_tables.dart';

/// Counts the requests of the rate limits in a DynamoDB table. All instances of the app share the counts.
///
/// The store reads the counter of each check with one consistent `BatchGetItem`. It decides with
/// `RateLimitCounting`, so it counts the same as `InMemoryRateLimitStore`. If the request is allowed, it writes
/// each counter in one `TransactWriteItems`, with a condition on the version of each counter. If another request
/// changed a counter first, the store reads and decides again, [attempts] times at most.
///
/// A limited request makes no write. Make the table with [tableDefinition]. Make the TTL of DynamoDB active for
/// the attribute `ttl`.
final class DynamoRateLimitStore implements RateLimitStore {
  /// Makes the store on the [table].
  const DynamoRateLimitStore({required this.client, required this.table, this.attempts = 5});

  /// The input of `CreateTable` for a table with the name [table]: the string key `pk`.
  static Map<String, Object?> tableDefinition(String table) => pkTableDefinition(table);

  /// The client of the root.
  final DynamoDbClient client;

  /// The name of the table.
  final String table;

  /// The most reads and writes for one request, if other requests change the same counters.
  final int attempts;

  @override
  Future<Checked<RateLimitDecision>> consume(List<RateLimitCheck> checks, {required DateTime now}) async {
    if (checks.isEmpty) return const Pass(Allowed([]));
    final keys = {for (final check in checks) RateLimitCounting.keyOf(check)};
    for (var attempt = 0; attempt < attempts; attempt++) {
      final read = await _read(keys);
      if (read case Fail(:final issues)) return Fail(issues);
      final items = read.valueOrNull!;
      final steps = _steps(checks, items, now);
      final decision = RateLimitCounting.decide(checks, steps);
      if (decision is Limited) return Pass(decision);
      switch (await _write(items, _nextCounters(checks, steps))) {
        case Pass():
          return Pass(decision);
        case Fail(:final issues) when !_raced(issues):
          return Fail(issues);
        // Another request changed a counter first. Read the counters again.
        case Fail():
      }
    }
    return Fail(Issues.single(UnitOfWork.concurrentUpdate));
  }

  /// Reads the items of the counters of the [keys], with a consistent read. The result maps each key to its item.
  Future<Checked<Map<String, Map<String, Object?>>>> _read(Set<String> keys) async {
    final read = await client('BatchGetItem', {
      'RequestItems': {
        table: {
          'Keys': [
            for (final key in keys) {'pk': textValue(key)},
          ],
          'ConsistentRead': true,
        },
      },
    });
    return read.map((value) {
      final found = ((value['Responses'] as Map<String, Object?>?)?[table] as List<Object?>?) ?? const [];
      return {for (final item in found.cast<Map<String, Object?>>()) textOf('pk', item)!: item};
    });
  }

  /// Gives the step of each of the [checks] at [now], from the counter in the [items].
  static List<RateLimitStep> _steps(
    List<RateLimitCheck> checks,
    Map<String, Map<String, Object?>> items,
    DateTime now,
  ) => [
    for (final check in checks) RateLimitCounting.step(check, now, _counterOf(items[RateLimitCounting.keyOf(check)])),
  ];

  /// Gives the next counter of each key of the [checks], from the [steps].
  ///
  /// Two checks with one key share a counter. The last step of the key wins, the same as in the memory store.
  static Map<String, RateLimitCounter> _nextCounters(List<RateLimitCheck> checks, List<RateLimitStep> steps) => {
    // The lists have the same length, so the index is always in the range.
    // ignore: avoid-unsafe-collection-methods
    for (final (index, step) in steps.indexed) RateLimitCounting.keyOf(checks[index]): step.next,
  };

  /// Writes the [next] counters in one transaction. The version of each item of [items] must not change.
  Future<Checked<Map<String, Object?>>> _write(
    Map<String, Map<String, Object?>> items,
    Map<String, RateLimitCounter> next,
  ) => client('TransactWriteItems', {
    'TransactItems': [
      for (final MapEntry(:key, value: counter) in next.entries)
        {
          'Put': {
            'TableName': table,
            'Item': _itemOf(key, counter, _version(items[key]) + 1),
            'ConditionExpression': items[key] == null ? 'attribute_not_exists(pk)' : 'version = :version',
            if (items[key] != null) 'ExpressionAttributeValues': {':version': numberValue(_version(items[key]))},
          },
        },
    ],
  });

  static Map<String, Object?> _itemOf(String key, RateLimitCounter counter, int version) => {
    'pk': textValue(key),
    'version': numberValue(version),
    'expiresAt': numberValue(counter.expiresAt.microsecondsSinceEpoch),
    'ttl': numberValue(counter.expiresAt.millisecondsSinceEpoch ~/ 1000 + 1),
    ...switch (counter) {
      WindowCounter(:final start, :final current, :final previous) => {
        'start': numberValue(start.microsecondsSinceEpoch),
        'current': numberValue(current),
        'previous': numberValue(previous),
      },
      BucketCounter(:final tokens, :final at) => {
        'tokens': {'N': '$tokens'},
        'at': numberValue(at.microsecondsSinceEpoch),
      },
    },
  };

  static RateLimitCounter? _counterOf(Map<String, Object?>? item) {
    if (item == null) return null;
    final expiresAt = _time('expiresAt', item)!;
    if (item.containsKey('tokens')) {
      final tokens = double.parse((item['tokens']! as Map<String, Object?>)['N']! as String);
      return BucketCounter(tokens, _time('at', item)!, expiresAt: expiresAt);
    }
    return WindowCounter(_time('start', item)!, intOf('current', item), intOf('previous', item), expiresAt: expiresAt);
  }

  static int _version(Map<String, Object?>? item) => item == null ? 0 : intOf('version', item);

  static DateTime? _time(String name, Map<String, Object?> item) =>
      item.containsKey(name) ? .fromMicrosecondsSinceEpoch(intOf(name, item), isUtc: true) : null;

  static bool _raced(Issues issues) => issues.any(
    (issue) => switch (issue.kind) {
      Conflict(:final reason) => reason == 'condition_failed' || reason == UnitOfWork.concurrentUpdate.reason,
      // An issue has many kinds, and an app adds its own. The other kinds share one answer.
      // ignore: avoid-wildcard-cases-with-sealed-classes
      _ => false,
    },
  );
}
