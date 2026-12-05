/// The idempotency store of DynamoDB, with a leased claim.
library;

import 'dart:convert';
import 'dart:math';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'batched_unit_of_work.dart';
import 'dynamo_attributes.dart';
import 'dynamo_db_client.dart';
import 'dynamo_tables.dart';

/// Keeps the idempotency keys in a DynamoDB table, with a claim that has a lease.
///
/// - [claim] is its own conditional write. It succeeds if the key is not there, or if the time of the record
///   ended. A crashed request thus holds the key only until its lease ends. The claim has a random token.
/// - [complete] adds an `Update` to the batch of the work. The response thus commits with the data of the request.
///   The update needs a claim that is not complete and whose lease did not end. If this store made the claim, the
///   update also needs its token. Thus a request that lost its claim to a new request does not commit.
/// - [release] deletes the record at once, if it is still a claim. If this store made the claim, the delete also
///   needs its token. The engine calls it after a rollback, also when the work is closed.
///
/// The table has the string key `pk`. Make it with [tableDefinition]. Make the TTL of DynamoDB active for the
/// attribute `ttl`, so that DynamoDB deletes the old records. A record whose time ended does not count before the
/// deletion.
final class DynamoIdempotencyStore implements IdempotencyStore {
  /// Makes the store for one request. Give the [client] of the root and the [batch] of the work.
  DynamoIdempotencyStore({
    required this.client,
    required this.batch,
    required this.table,
    Clock clock = const Clock.system(),
  }) : _clock = clock;

  /// The input of `CreateTable` for a table with the name [table]: the string key `pk`, and payment for each
  /// request.
  static Map<String, Object?> tableDefinition(String table) => pkTableDefinition(table);

  /// The client of the root. The claim and the release use it.
  final DynamoDbClient client;

  /// The batch of the work. The completion goes in it.
  final TransactWrite batch;

  /// The name of the table.
  final String table;

  final Clock _clock;

  /// The token of each claim that this store made, by the key of the record.
  final _tokens = <String, String>{};

  static final _random = Random.secure();

  @override
  Future<Checked<IdempotencyClaim>> claim(
    IdempotencyScopedKey key,
    String fingerprint, {
    required Duration lease,
  }) async {
    // A record can end between the failed write and the read. Then try the write again, two times at most.
    for (var attempt = 0; attempt < 3; attempt++) {
      final now = _clock.now().toUtc();
      final token = _newToken();
      switch (await client('PutItem', _claimPut(key, fingerprint, (now: now, until: now.add(lease), token: token)))) {
        case Pass():
          _tokens[_pk(key)] = token;
          return const Pass(Fresh());
        case Fail(:final issues) when !isConditionFailed(issues):
          return Fail(issues);
        case Fail():
      }
      if (await _liveClaim(key, fingerprint, now) case final claim?) return claim;
    }
    return Fail(Issues.single(UnitOfWork.concurrentUpdate));
  }

  /// Gives the `PutItem` request of a new claim of the [key] with the [fingerprint] and the [claim] values.
  ///
  /// The write passes only if there is no record, or if the record ended before the time of the claim.
  Map<String, Object?> _claimPut(
    IdempotencyScopedKey key,
    String fingerprint,
    ({DateTime now, DateTime until, String token}) claim,
  ) => {
    'TableName': table,
    'Item': {
      'pk': {'S': _pk(key)},
      'fingerprint': {'S': fingerprint},
      'state': {'S': 'claimed'},
      'token': {'S': claim.token},
      ..._times(claim.until),
    },
    'ConditionExpression': 'attribute_not_exists(pk) OR #until < :now',
    'ExpressionAttributeNames': {'#until': 'until'},
    'ExpressionAttributeValues': {
      ':now': {'N': '${claim.now.millisecondsSinceEpoch}'},
    },
  };

  /// Reads the record of the [key], and gives the claim on it, or `null` if the record ended at [now].
  Future<Checked<IdempotencyClaim>?> _liveClaim(IdempotencyScopedKey key, String fingerprint, DateTime now) async {
    final read = await client('GetItem', {
      'TableName': table,
      'Key': {
        'pk': {'S': _pk(key)},
      },
      'ConsistentRead': true,
    });
    switch (read) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        final item = value['Item'] as Map<String, Object?>?;
        if (item == null || int.parse(attributeOf('N', 'until', item)!) < now.millisecondsSinceEpoch) return null;
        return Pass(_claimOf(fingerprint, item));
    }
  }

  /// Adds the [response] of the claimed [key] to the batch of the work. The store keeps the Data as JSON. Thus a
  /// timestamp, bytes and a decimal become text, the same as in a JSON response.
  ///
  /// If the claim is not there at the commit, the commit fails with `Conflict`. The claim is not there if it is
  /// complete, if its lease ended, or if a different claim of this store's key replaced it.
  @override
  Future<Checked<void>> complete(
    IdempotencyScopedKey key,
    StoredResponse response, {
    required Duration retention,
  }) async {
    switch (_encoded(response)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: final encoded):
        final now = _clock.now().toUtc();
        return batch.add(_completeUpdate(key, encoded, (now: now, until: now.add(retention))));
    }
  }

  /// Gives the [response] as JSON text: the status, the headers, the Data and the contract.
  static Checked<String> _encoded(StoredResponse response) => StoredData.toJson(response.data).map(
    (value) => jsonEncode({
      'status': response.status,
      'headers': StoredResponse.headersToJson(response.headers),
      'data': value,
      'contract': response.contract,
    }),
  );

  /// Gives the `Update` of the claim of the [key] to the [encoded] response, kept until the end of the [times].
  ///
  /// The update passes only if the claim is live at the time `now`, and is the claim of this store.
  Map<String, Object?> _completeUpdate(
    IdempotencyScopedKey key,
    String encoded,
    ({DateTime now, DateTime until}) times,
  ) {
    final token = _tokens[_pk(key)];
    return {
      'Update': {
        'TableName': table,
        'Key': {
          'pk': {'S': _pk(key)},
        },
        'UpdateExpression': 'SET #state = :completed, #response = :response, #until = :until, #ttl = :ttl',
        'ConditionExpression': [
          '#state = :claimed AND #until >= :now',
          if (token != null) '#token = :token',
        ].join(' AND '),
        'ExpressionAttributeNames': _completeNames(token),
        'ExpressionAttributeValues': _completeValues(encoded, times, token: token),
      },
    };
  }

  /// Gives the names of the attributes of the `Update` of a claim. The [token] adds the name `#token`.
  static Map<String, Object?> _completeNames(String? token) => {
    '#state': 'state',
    '#response': 'response',
    '#until': 'until',
    '#ttl': 'ttl',
    if (token != null) '#token': 'token',
  };

  /// Gives the values of the `Update` of a claim to the [encoded] response, with the [times] and the [token].
  static Map<String, Object?> _completeValues(
    String encoded,
    ({DateTime now, DateTime until}) times, {
    required String? token,
  }) {
    final ends = _times(times.until);
    return {
      ':completed': {'S': 'completed'},
      ':claimed': {'S': 'claimed'},
      ':response': {'S': encoded},
      ':now': {'N': '${times.now.millisecondsSinceEpoch}'},
      ':until': ends['until'],
      ':ttl': ends['ttl'],
      if (token != null) ':token': {'S': token},
    };
  }

  /// Deletes the claim of the [key] at once. A key that is not there passes.
  ///
  /// The store does not delete a complete record. If this store made the claim, it deletes only that claim. Thus a
  /// request that lost its claim does not delete the claim of a new request.
  @override
  Future<Checked<void>> release(IdempotencyScopedKey key) async {
    final token = _tokens.remove(_pk(key));
    final deleted = await client('DeleteItem', {
      'TableName': table,
      'Key': {
        'pk': {'S': _pk(key)},
      },
      'ConditionExpression': ['#state = :claimed', if (token != null) '#token = :token'].join(' AND '),
      'ExpressionAttributeNames': {'#state': 'state', if (token != null) '#token': 'token'},
      'ExpressionAttributeValues': {
        ':claimed': {'S': 'claimed'},
        if (token != null) ':token': {'S': token},
      },
    });
    return switch (deleted) {
      Pass() => Checked.ok,
      // The record is complete, or it is the claim of a different request. Then there is nothing to release.
      Fail(:final issues) when isConditionFailed(issues) => Checked.ok,
      Fail(:final issues) => Fail(issues),
    };
  }

  /// Gives a new random token of 128 bits, as hexadecimal text.
  static String _newToken() => [
    for (var i = 0; i < 4; i++) _random.nextInt(1 << 32).toRadixString(16).padLeft(8, '0'),
  ].join();

  /// The key of the record: the subject, the endpoint and the key, as a JSON list. Thus no part can change another.
  static String _pk(IdempotencyScopedKey key) => jsonEncode([key.subject, key.endpoint, key.key]);

  /// The end of the record in milliseconds, and the `ttl` of DynamoDB in seconds.
  static Map<String, Object?> _times(DateTime until) => {
    'until': {'N': '${until.millisecondsSinceEpoch}'},
    'ttl': {'N': '${until.millisecondsSinceEpoch ~/ Duration.millisecondsPerSecond + 1}'},
  };

  /// Gives the claim on a key from its live [item].
  static IdempotencyClaim _claimOf(String fingerprint, Map<String, Object?> item) => IdempotencyClaim.ofStored(
    fingerprint: fingerprint,
    storedFingerprint: textOf('fingerprint', item),
    response: _responseOf(item),
  );

  /// Gives the stored response of the [item], or `null` if the item is still a claim.
  static StoredResponse? _responseOf(Map<String, Object?> item) {
    if (textOf('state', item) != 'completed') return null;
    final stored = jsonDecode(textOf('response', item)!) as Map<String, Object?>;
    return StoredResponse(
      status: stored['status']! as int,
      headers: StoredResponse.headersFromJson(stored['headers']),
      data: stored['data'],
      contract: stored['contract'] as String?,
    );
  }
}
