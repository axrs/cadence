part of 'dynamo_outbox_store.dart';

/// One claim of the open entries: it reads the pages of the index `open`, and claims each due entry.
final class _ClaimRun {
  _ClaimRun(this._store, {required this.now, required this.limit, required this.lease, required this.eagerGrace});

  final DynamoOutboxStore _store;

  /// The time of the claim in milliseconds.
  final int now;

  /// The maximum number of entries to claim.
  final int limit;

  /// The lease of each claimed entry.
  final Duration lease;

  /// The time that a new eager entry waits before the first claim.
  final Duration eagerGrace;

  /// The ordering keys of the open entries that the run read.
  final blocked = <String>{};

  /// The entries that the run claimed.
  final claimed = <OutboxEntry>[];

  /// Reads each page of the open entries until the run has [limit] entries, and gives the claimed entries.
  ///
  /// If a read or a claim fails, gives a `Fail`.
  Future<Checked<List<OutboxEntry>>> all() async {
    Object? start;
    do {
      final Map<String, Object?> value;
      switch (await _store.client('Query', _store._openQuery(start))) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(value: final read):
          value = read;
      }
      if (await _claimEach(itemsOf(value)) case Fail(:final issues)) return Fail(issues);
      start = value['LastEvaluatedKey'];
    } while (start != null && claimed.length < limit);
    return Pass(claimed);
  }

  /// Whether an earlier open entry has the ordering [key]. Then the entry with the key waits.
  bool _heldBack(String? key) => key != null && blocked.contains(key);

  /// Claims each due entry of the [items] that no earlier open entry holds back, until the run has [limit] entries.
  Future<Checked<void>> _claimEach(Iterable<Map<String, Object?>> items) async {
    for (final item in items) {
      if (claimed.length >= limit) return Checked.ok;
      final key = textOf('orderingKey', item);
      // An earlier open entry with the same key holds this entry back.
      if (_heldBack(key)) continue;
      if (key != null) blocked.add(key);
      if (_dueOf(item, eagerGrace) > now) continue;
      switch (await _store._claimOne(item, now: now, lease: lease)) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(:final value?):
          claimed.add(value);
        case Pass():
      }
    }
    return Checked.ok;
  }
}

/// Gives the time in milliseconds when a relay can claim the open entry [item].
///
/// A claimed entry waits for the end of its lease. A new eager entry waits for the [eagerGrace].
int _dueOf(Map<String, Object?> item, Duration eagerGrace) => switch (textOf('status', item)) {
  'claimed' => intOf('leaseUntil', item),
  _ when intOf('attempts', item) == 0 && _bool('eager', item) => intOf('recordedAt', item) + eagerGrace.inMilliseconds,
  _ => intOf('due', item),
};

OutboxRecord _recordOf(Map<String, Object?> item) {
  final envelope = _envelopeOf(item);
  return OutboxRecord(
    effectId: envelope.effectId,
    type: envelope.type,
    endpoint: envelope.endpoint,
    status: textOf('status', item) ?? 'pending',
    attempts: intOf('attempts', item),
    recordedAt: envelope.recordedAt,
    due: DateTime.fromMillisecondsSinceEpoch(intOf('due', item), isUtc: true),
    issues: [
      for (final issue in (_json('issues', item) as List<Object?>?) ?? const [])
        if (issue case {'code': final String code}) code,
    ],
  );
}

/// The width of the record time in a sort key. A time in milliseconds has at most 15 digits until the year 33658.
const _timeWidth = 15;

Map<String, Object?> _itemOf(EffectEnvelope envelope, Object? data) {
  final recorded = envelope.recordedAt.toUtc().millisecondsSinceEpoch;
  return {
    'pk': textValue(envelope.effectId),
    'open': textValue('open'),
    // The record time first, with a fixed width, so the index sorts the entries by time.
    'sk': textValue('${recorded.toString().padLeft(_timeWidth, '0')}#${envelope.effectId}'),
    'status': textValue('pending'),
    'attempts': numberValue(0),
    'due': numberValue(recorded),
    'recordedAt': numberValue(recorded),
    'eager': {'BOOL': envelope.eager},
    if (envelope.orderingKey case final key?) 'orderingKey': textValue(key),
    'envelope': textValue(jsonEncode(_envelopeJson(envelope, data))),
  };
}

/// Gives the parts of the [envelope] that the item keeps as JSON, with the stored [data].
Map<String, Object?> _envelopeJson(EffectEnvelope envelope, Object? data) => {
  'type': envelope.type,
  'data': data,
  'requestId': envelope.requestId,
  'endpoint': envelope.endpoint,
  'traceId': envelope.traceId,
  'traceparent': envelope.traceparent,
  'subject': envelope.subject,
  'version': envelope.version,
};

EffectEnvelope _envelopeOf(Map<String, Object?> item) {
  final stored = _json('envelope', item)! as Map<String, Object?>;
  return EffectEnvelope(
    effectId: EffectId(textOf('pk', item)!),
    type: stored['type']! as String,
    data: stored['data'],
    eager: _bool('eager', item),
    requestId: RequestId(stored['requestId']! as String),
    endpoint: stored['endpoint']! as String,
    recordedAt: DateTime.fromMillisecondsSinceEpoch(intOf('recordedAt', item), isUtc: true),
    orderingKey: textOf('orderingKey', item),
    traceId: stored['traceId'] as String?,
    traceparent: stored['traceparent'] as String?,
    subject: stored['subject'] as String?,
    version: stored['version'] as String?,
  );
}

bool _bool(String name, Map<String, Object?> item) => (item[name] as Map<String, Object?>?)?['BOOL'] == true;

Object? _json(String name, Map<String, Object?> item) => switch (textOf(name, item)) {
  final text? => jsonDecode(text),
  null => null,
};

Checked<void> _done(Checked<Object?> result) => switch (result) {
  Pass() => .ok,
  Fail(:final issues) => Fail(issues),
};
