/// The unit of work of DynamoDB: the writes of a request go in one `TransactWriteItems` call.
library;

import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'dynamo_db_client.dart';

/// The writes of one work. The stores of the request add their writes, and the commit sends all of them together.
///
/// Each item is one element of `TransactItems`: a map with one key, `Put`, `Update`, `Delete` or `ConditionCheck`.
/// The reads of a store do not go through the batch. They see the data before the commit.
final class TransactWrite {
  TransactWrite._(this._work);

  /// The maximum number of items in one `TransactWriteItems` call.
  static const maxItems = 100;

  final Work<Object?> _work;
  final _items = <Map<String, Object?>>[];

  /// Checks that a store can use the work of this batch now. See `Work.check`.
  ///
  /// If the work is not open, gives a `Fail`, as `Work.check` does.
  Checked<void> check() => _work.check();

  /// The items in the order that the stores added them.
  List<Map<String, Object?>> get items => .unmodifiable(_items);

  /// Adds the [item], for example `{'Put': {'TableName': 'orders', 'Item': {...}}}`.
  ///
  /// If the work is not open, or the call comes from a different request, gives the `Fail` of `Work.check`. If the
  /// batch has [maxItems] items, gives a `Fail` with `TooLarge`. This method does not throw.
  Checked<void> add(Map<String, Object?> item) {
    if (_work.check() case Fail(:final issues)) return Fail(issues);
    if (_items.length >= maxItems) {
      return Fail(Issues.single(const TooLarge(Bound(measure: .items, limit: maxItems))));
    }
    _items.add(item);
    return .ok;
  }

  /// Adds a `Put` of the [item] to the [table]. Give a [condition] with its [names] and [values] if necessary.
  ///
  /// If the work is not open, or the batch is full, gives a `Fail`.
  Checked<void> put(
    String table,
    Map<String, Object?> item, {
    String? condition,
    Map<String, String>? names,
    Map<String, Object?>? values,
  }) => add({
    'Put': {
      'TableName': table,
      'Item': item,
      'ConditionExpression': ?condition,
      'ExpressionAttributeNames': ?names,
      'ExpressionAttributeValues': ?values,
    },
  });

  /// Adds a `Delete` of the item with the [key] in the [table].
  ///
  /// If the work is not open, or the batch is full, gives a `Fail`.
  Checked<void> delete(String table, Map<String, Object?> key, {String? condition}) => add({
    'Delete': {'TableName': table, 'Key': key, 'ConditionExpression': ?condition},
  });
}

/// A `UnitOfWork` for DynamoDB. The work collects the writes of the request in a [TransactWrite]. The commit sends
/// them in one `TransactWriteItems` call, so all of them happen, or none of them.
///
/// ```dart
/// final work = BatchedUnitOfWork<ShopRoot, ShopDeps>(
///   client: (root) => root.dynamo,
///   bind: (root, batch, work) => ShopDeps.bound(root, batch, work),
///   unbound: ShopDeps.unbound,
/// );
/// ```
///
/// The outbox store and the idempotency store add their items to the same batch. Thus the effects and the data
/// commit together. The isolation and the read-only mode of the `WorkOptions` do not apply to DynamoDB.
final class BatchedUnitOfWork<R, D> implements UnitOfWork<R, D> {
  /// Makes a unit of work from the functions of the app.
  ///
  /// - [client]: gives the client of the root.
  /// - [bind]: makes the request dependencies, with stores that add their writes to the batch.
  /// - [unbound]: makes the request dependencies with no work. It is optional.
  /// - [retry]: the attempts for a transaction conflict. The default is 3 attempts.
  BatchedUnitOfWork({
    required DynamoDbClient Function(R root) client,
    required D Function(R root, TransactWrite batch, Work<D> work) bind,
    this.unbound,
    this.retry = const RetryPolicy(),
    Random? random,
  }) : _client = client,
       _bind = bind,
       _random = random ?? Random.secure();

  final DynamoDbClient Function(R root) _client;
  final D Function(R root, TransactWrite batch, Work<D> work) _bind;
  final Random _random;

  @override
  final D Function(R root)? unbound;

  @override
  final RetryPolicy retry;

  @override
  Future<Checked<Work<D>>> begin(R root, {required String requestId, WorkOptions options = const WorkOptions()}) async {
    final work = _BatchedWork<D>(WorkId(requestId), _client(root), _random);
    work.deps = _bind(root, work.batch, work);
    return Pass(work);
  }
}

final class _BatchedWork<D> implements Work<D> {
  _BatchedWork(this.id, this._client, this._random) {
    batch = TransactWrite._(this);
  }

  @override
  final WorkId id;

  // The `bind` function makes the dependencies after the work. Thus the field is late.
  @override
  late final D deps;

  late final TransactWrite batch;
  final DynamoDbClient _client;
  final Random _random;

  @override
  WorkState state = .open;

  @override
  Checked<void> check() => Work.checkFor(this);

  @override
  Future<Checked<void>> commit() => _settle(() async {
    if (batch._items.isEmpty) return Checked.ok;
    final result = await _client('TransactWriteItems', {
      'TransactItems': batch._items,
      // A new token for each commit. A token of an earlier attempt can give its old result again.
      'ClientRequestToken': requestToken(_random),
    });
    return switch (result) {
      Pass() => Checked.ok,
      Fail(:final issues) => Fail(issues),
    };
  });

  @override
  Future<Checked<void>> rollback() => _settle(() async {
    // Nothing went to DynamoDB before the commit. Discard the writes.
    batch._items.clear();
    return Checked.ok;
  });

  Future<Checked<void>> _settle(Future<Checked<void>> Function() step) async {
    if (state != .open) return Fail(Issues.single(const WorkClosed()));
    state = .settling;
    try {
      return await step();
    } finally {
      state = .closed;
    }
  }

  @override
  String toString() => 'Work($id, ${state.name}, ${batch._items.length} items)';
}
