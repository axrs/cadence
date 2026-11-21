/// The subscriptions and the log of outgoing webhooks in DynamoDB tables.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';

import 'dynamo_db_client.dart';

/// A [SubscriptionStore] and a [DeliveryStore] on two DynamoDB tables.
///
/// Each method calls DynamoDB at once, not in the work of a request. Make the tables with [subscriptionsDefinition] and
/// [attemptsDefinition]. `enabledFor` reads the subscriptions with a `Scan`, so the store fits some thousands of
/// subscriptions. Delete the old attempts with [prune] in a scheduled job.
final class DynamoWebhookStore implements SubscriptionStore, DeliveryStore {
  /// Makes the store on the tables [subscriptionTable] and [attemptTable].
  const DynamoWebhookStore({
    required this.client,
    this.subscriptionTable = 'cadence_webhook_subscriptions',
    this.attemptTable = 'cadence_webhook_attempts',
  });

  /// The client of DynamoDB.
  final DynamoDbClient client;

  /// The name of the table of the subscriptions.
  final String subscriptionTable;

  /// The name of the table of the attempts.
  final String attemptTable;

  /// The definition of the table of the subscriptions, for `CreateTable`.
  static Map<String, Object?> subscriptionsDefinition(String table) => {
    'TableName': table,
    'AttributeDefinitions': [
      {'AttributeName': 'pk', 'AttributeType': 'S'},
    ],
    'KeySchema': [
      {'AttributeName': 'pk', 'KeyType': 'HASH'},
    ],
    'BillingMode': 'PAY_PER_REQUEST',
  };

  /// The definition of the table of the attempts, for `CreateTable`. The sort key starts with the time.
  static Map<String, Object?> attemptsDefinition(String table) => {
    'TableName': table,
    'AttributeDefinitions': [
      {'AttributeName': 'pk', 'AttributeType': 'S'},
      {'AttributeName': 'sk', 'AttributeType': 'S'},
    ],
    'KeySchema': [
      {'AttributeName': 'pk', 'KeyType': 'HASH'},
      {'AttributeName': 'sk', 'KeyType': 'RANGE'},
    ],
    'BillingMode': 'PAY_PER_REQUEST',
  };

  static const _exists = 'attribute_exists(pk)';

  @override
  Future<Checked<void>> save(WebhookSubscription subscription) async =>
      (await client('PutItem', {'TableName': subscriptionTable, 'Item': _itemOf(subscription)})).map((_) {});

  @override
  Future<Checked<WebhookSubscription?>> find(String id) async =>
      (await client('GetItem', {
        'TableName': subscriptionTable,
        'Key': _key(id),
        'ConsistentRead': true,
      })).map(
        (output) =>
            output['Item'] is Map<String, Object?> ? _subscriptionOf(output['Item']! as Map<String, Object?>) : null,
      );

  @override
  Future<Checked<List<WebhookSubscription>>> enabledFor(String eventType) async {
    final found = <WebhookSubscription>[];
    Object? start;
    do {
      switch (await client('Scan', {
        'TableName': subscriptionTable,
        'ConsistentRead': true,
        'FilterExpression': '#state = :enabled AND (contains(event_types, :type) OR contains(event_types, :all))',
        'ExpressionAttributeNames': {'#state': 'state'},
        'ExpressionAttributeValues': {
          ':enabled': {'S': 'enabled'},
          ':type': {'S': eventType},
          ':all': {'S': '*'},
        },
        'ExclusiveStartKey': ?start,
      })) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(:final value):
          for (final item in (value['Items'] as List<Object?>? ?? const []).cast<Map<String, Object?>>()) {
            found.add(_subscriptionOf(item));
          }
          start = value['LastEvaluatedKey'];
      }
    } while (start != null);
    return Pass(found..sort((a, b) => a.id.compareTo(b.id)));
  }

  @override
  Future<Checked<WebhookSubscription>> recordOutcome(
    String id, {
    required bool delivered,
    required DateTime at,
  }) async => (await _update(id, {
    'UpdateExpression': delivered ? 'REMOVE failing_since' : 'SET failing_since = if_not_exists(failing_since, :at)',
    if (!delivered) 'ExpressionAttributeValues': {':at': _time(at)},
    'ReturnValues': 'ALL_NEW',
  })).map((output) => _subscriptionOf(output['Attributes']! as Map<String, Object?>));

  @override
  Future<Checked<void>> disable(String id, {required DateTime at, required String reason}) async => (await _update(id, {
    'UpdateExpression': 'SET #state = :disabled, disabled_at = :at, disabled_reason = :reason',
    'ExpressionAttributeNames': {'#state': 'state'},
    'ExpressionAttributeValues': {
      ':disabled': {'S': 'disabled'},
      ':at': _time(at),
      ':reason': {'S': reason},
    },
  })).map((_) {});

  @override
  Future<Checked<void>> enable(String id) async => (await _update(id, {
    'UpdateExpression': 'SET #state = :enabled REMOVE failing_since, disabled_at, disabled_reason',
    'ExpressionAttributeNames': {'#state': 'state'},
    'ExpressionAttributeValues': {
      ':enabled': {'S': 'enabled'},
    },
  })).map((_) {});

  @override
  Future<Checked<void>> delete(String id) async => _orNotFound(
    id,
    await client('DeleteItem', {'TableName': subscriptionTable, 'Key': _key(id), 'ConditionExpression': _exists}),
  ).map((_) {});

  @override
  Future<Checked<void>> record(WebhookAttempt attempt) async => (await client('PutItem', {
    'TableName': attemptTable,
    'Item': {
      'pk': {'S': attempt.subscriptionId},
      // The time comes first, so a query in the reverse sequence gives the newest attempt first.
      'sk': {'S': '${'${attempt.at.millisecondsSinceEpoch}'.padLeft(15, '0')}#${attempt.messageId}#${attempt.attempt}'},
      'message_id': {'S': attempt.messageId},
      'event_type': {'S': attempt.eventType},
      'attempt': {'N': '${attempt.attempt}'},
      'started_at': _time(attempt.at),
      'outcome': {'S': attempt.outcome.name},
      if (attempt.status case final status?) 'status': {'N': '$status'},
      if (attempt.error case final error?) 'error': {'S': error},
      'duration_ms': {'N': '${attempt.duration.inMilliseconds}'},
    },
  })).map((_) {});

  @override
  Future<Checked<List<WebhookAttempt>>> attempts(String subscriptionId, {int limit = 50}) async => (await client(
    'Query',
    {
      'TableName': attemptTable,
      'KeyConditionExpression': 'pk = :pk',
      'ExpressionAttributeValues': {
        ':pk': {'S': subscriptionId},
      },
      'ScanIndexForward': false,
      'Limit': limit,
      'ConsistentRead': true,
    },
  )).map((output) => [for (final item in _items(output)) _attemptOf(item)]);

  @override
  Future<Checked<int>> prune({required DateTime before}) async {
    var removed = 0;
    Object? start;
    do {
      final List<Map<String, Object?>> old;
      switch (await client('Scan', {
        'TableName': attemptTable,
        'ProjectionExpression': 'pk, sk',
        'FilterExpression': 'started_at < :before',
        'ExpressionAttributeValues': {':before': _time(before)},
        'ExclusiveStartKey': ?start,
      })) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(:final value):
          old = _items(value);
          start = value['LastEvaluatedKey'];
      }
      for (final key in old) {
        if (await client('DeleteItem', {'TableName': attemptTable, 'Key': key}) case Fail(:final issues)) {
          return Fail(issues);
        }
        removed++;
      }
    } while (start != null);
    return Pass(removed);
  }

  Future<Checked<Map<String, Object?>>> _update(String id, Map<String, Object?> input) async => _orNotFound(
    id,
    await client('UpdateItem', {
      'TableName': subscriptionTable,
      'Key': _key(id),
      'ConditionExpression': _exists,
      ...input,
    }),
  );

  /// Changes a failed condition into `NotFound`: the subscription does not exist.
  static Checked<T> _orNotFound<T>(String id, Checked<T> result) => switch (result) {
    Fail(:final issues) when issues.first.kind == const Conflict(reason: 'condition_failed') => Fail(
      Issues.single(NotFound('subscription', id)),
    ),
    _ => result,
  };

  static Map<String, Object?> _key(String id) => {
    'pk': {'S': id},
  };

  static Map<String, Object?> _time(DateTime at) => {'N': '${at.millisecondsSinceEpoch}'};

  static DateTime? _timeOf(Object? value) => switch (value) {
    {'N': final String n} => DateTime.fromMillisecondsSinceEpoch(int.parse(n), isUtc: true),
    _ => null,
  };

  static String? _text(Object? value) => switch (value) {
    {'S': final String s} => s,
    _ => null,
  };

  static List<String> _texts(Object? value) => switch (value) {
    {'L': final List<Object?> list} => [for (final item in list) ?_text(item)],
    _ => const [],
  };

  static List<Map<String, Object?>> _items(Map<String, Object?> output) =>
      (output['Items'] as List<Object?>? ?? const []).cast<Map<String, Object?>>();

  static Map<String, Object?> _itemOf(WebhookSubscription s) => {
    'pk': {'S': s.id},
    'url': {'S': '${s.url}'},
    'secrets': {
      'L': [
        for (final secret in s.secrets) {'S': secret},
      ],
    },
    'event_types': {
      'L': [
        for (final type in s.eventTypes) {'S': type},
      ],
    },
    'state': {'S': s.state.name},
    if (s.failingSince case final at?) 'failing_since': _time(at),
    if (s.disabledAt case final at?) 'disabled_at': _time(at),
    if (s.disabledReason case final reason?) 'disabled_reason': {'S': reason},
  };

  static WebhookSubscription _subscriptionOf(Map<String, Object?> item) => WebhookSubscription(
    id: _text(item['pk'])!,
    url: Uri.parse(_text(item['url'])!),
    secrets: _texts(item['secrets']),
    eventTypes: _texts(item['event_types']).toSet(),
    state: SubscriptionState.values.byName(_text(item['state'])!),
    failingSince: _timeOf(item['failing_since']),
    disabledAt: _timeOf(item['disabled_at']),
    disabledReason: _text(item['disabled_reason']),
  );

  static WebhookAttempt _attemptOf(Map<String, Object?> item) => WebhookAttempt(
    subscriptionId: _text(item['pk'])!,
    messageId: _text(item['message_id'])!,
    eventType: _text(item['event_type'])!,
    attempt: int.parse((item['attempt']! as Map<String, Object?>)['N']! as String),
    at: _timeOf(item['started_at'])!,
    outcome: AttemptOutcome.values.byName(_text(item['outcome'])!),
    status: switch (item['status']) {
      {'N': final String n} => int.parse(n),
      _ => null,
    },
    error: _text(item['error']),
    duration: Duration(milliseconds: int.parse((item['duration_ms']! as Map<String, Object?>)['N']! as String)),
  );
}
