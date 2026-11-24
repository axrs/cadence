/// The rate limit store of DynamoDB.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'dynamo_db_client.dart';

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
  static Map<String, Object?> tableDefinition(String table) => {
    'TableName': table,
    'AttributeDefinitions': [
      {'AttributeName': 'pk', 'AttributeType': 'S'},
    ],
    'KeySchema': [
      {'AttributeName': 'pk', 'KeyType': 'HASH'},
    ],
    'BillingMode': 'PAY_PER_REQUEST',
  };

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
      final read = await client('BatchGetItem', {
        'RequestItems': {
          table: {
            'Keys': [
              for (final key in keys) {'pk': _s(key)},
            ],
            'ConsistentRead': true,
          },
        },
      });
      final Map<String, Map<String, Object?>> items;
      switch (read) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(:final value):
          final found = ((value['Responses'] as Map<String, Object?>?)?[table] as List<Object?>?) ?? const [];
          items = {for (final item in found.cast<Map<String, Object?>>()) _str(item, 'pk')!: item};
      }
      final steps = [
        for (final check in checks)
          RateLimitCounting.step(check, now, _counterOf(items[RateLimitCounting.keyOf(check)])),
      ];
      final decision = RateLimitCounting.decide(checks, steps);
      if (decision is Limited) return Pass(decision);
      // Two checks with one key share a counter. The last step of the key wins, the same as in the memory store.
      final next = {
        // The lists have the same length, so the index is always in the range.
        // ignore: avoid-unsafe-collection-methods
        for (final (index, step) in steps.indexed) RateLimitCounting.keyOf(checks[index]): step.next,
      };
      final written = await client('TransactWriteItems', {
        'TransactItems': [
          for (final MapEntry(:key, value: counter) in next.entries)
            {
              'Put': {
                'TableName': table,
                'Item': _itemOf(key, counter, _version(items[key]) + 1),
                'ConditionExpression': items[key] == null ? 'attribute_not_exists(pk)' : 'version = :version',
                if (items[key] != null) 'ExpressionAttributeValues': {':version': _n(_version(items[key]))},
              },
            },
        ],
      });
      switch (written) {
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

  static Map<String, Object?> _itemOf(String key, RateLimitCounter counter, int version) => {
    'pk': _s(key),
    'version': _n(version),
    'expiresAt': _n(counter.expiresAt.microsecondsSinceEpoch),
    'ttl': _n(counter.expiresAt.millisecondsSinceEpoch ~/ 1000 + 1),
    ...switch (counter) {
      WindowCounter(:final start, :final current, :final previous) => {
        'start': _n(start.microsecondsSinceEpoch),
        'current': _n(current),
        'previous': _n(previous),
      },
      BucketCounter(:final tokens, :final at) => {
        'tokens': {'N': '$tokens'},
        'at': _n(at.microsecondsSinceEpoch),
      },
    },
  };

  static RateLimitCounter? _counterOf(Map<String, Object?>? item) {
    if (item == null) return null;
    final expiresAt = _time(item, 'expiresAt')!;
    if (item.containsKey('tokens')) {
      final tokens = double.parse((item['tokens']! as Map<String, Object?>)['N']! as String);
      return BucketCounter(tokens, _time(item, 'at')!, expiresAt: expiresAt);
    }
    return WindowCounter(_time(item, 'start')!, _int(item, 'current'), _int(item, 'previous'), expiresAt: expiresAt);
  }

  static Map<String, Object?> _s(String value) => {'S': value};

  static Map<String, Object?> _n(int value) => {'N': '$value'};

  static String? _str(Map<String, Object?> item, String name) => (item[name] as Map<String, Object?>?)?['S'] as String?;

  static int _int(Map<String, Object?> item, String name) =>
      int.parse((item[name] as Map<String, Object?>?)?['N'] as String? ?? '0');

  static int _version(Map<String, Object?>? item) => item == null ? 0 : _int(item, 'version');

  static DateTime? _time(Map<String, Object?> item, String name) =>
      item.containsKey(name) ? .fromMicrosecondsSinceEpoch(_int(item, name), isUtc: true) : null;

  static bool _raced(Issues issues) => issues.any(
    (issue) => switch (issue.kind) {
      Conflict(:final reason) => reason == 'condition_failed' || reason == UnitOfWork.concurrentUpdate.reason,
      // An issue has many kinds, and an app adds its own. The other kinds share one answer.
      // ignore: avoid-wildcard-cases-with-sealed-classes
      _ => false,
    },
  );
}
