/// The stores that keep the traces of requests, for the explorer and the CLI.
library;

import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';

import '../codec/json_codec.dart';
import '../http/request_id.dart';
import '../telemetry/redaction.dart';
import 'decision_trace.dart';

/// One kept trace: the JSON Data of a [DecisionTrace], after the redaction.
///
/// The [data] has only JSON values, so each store can write it as it is. The explorer and `cadence trace` read the
/// panels from the [data].
final class StoredTrace {
  StoredTrace._({required this.data, required this.requestId, required this.status, required this.startedAt});

  /// Makes the stored form of the [trace]. The [redaction] applies before the store gets a value.
  ///
  /// A number that is not finite, for example `NaN` in a note, becomes its text, as in the log. If another value
  /// of the trace is not JSON, the result is a `Fail`. This method does not throw.
  static Checked<StoredTrace> of(DecisionTrace trace, {Redaction redaction = const Redaction.standard()}) =>
      const JsonCodec()
          .encode(_finite(trace.toData(redaction: redaction)))
          .andThen((body) => fromData(jsonDecode(utf8.decode(body.bytes!))));

  /// Reads a stored trace from its JSON [data], for example from a file.
  ///
  /// The [data] must be an object with the text `requestId`, the integer `status` and the RFC 3339 text
  /// `startedAt`. If not, the result is a `Fail` with an issue for each problem.
  static Checked<StoredTrace> fromData(Object? data) => _schema
      .parse(data)
      .map(
        (fields) => StoredTrace._(
          data: Map.unmodifiable(data! as Map<String, Object?>),
          requestId: RequestId(fields.requestId),
          status: fields.status,
          startedAt: fields.startedAt.toUtc(),
        ),
      );

  static const _schema = ObjectRule(_read, strict: false);

  static Checked<({String requestId, int status, DateTime startedAt})> _read(ObjectReader f) {
    final requestId = f.required('requestId', const TextRule(minLength: 1));
    final status = f.required('status', const Integer(min: 100, max: 599));
    final startedAt = f.required('startedAt', const Timestamp());
    return f.build(() => (requestId: requestId.value, status: status.value, startedAt: startedAt.value));
  }

  /// The JSON Data of the trace. See `DecisionTrace.toData`.
  final Map<String, Object?> data;

  /// The id of the request.
  final RequestId requestId;

  /// The status of the response.
  final int status;

  /// The time when the request started, in UTC.
  final DateTime startedAt;

  @override
  String toString() => 'StoredTrace($requestId $status)';
}

/// A place that keeps the traces of requests.
///
/// The app gives a trace to the store after the response, if the sampling keeps it. Each method gives a `Fail` for
/// a problem and does not throw.
///
/// - [RingBufferTraceStore] keeps the last traces in memory, for `cadence dev` and tests.
/// - `FileTraceStore` of `cadence_shelf` keeps each trace in a file on the local disk.
abstract interface class TraceStore {
  /// Keeps the [trace]. A trace with the same request id replaces the earlier trace.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<void>> save(StoredTrace trace);

  /// Gives the trace of the request [requestId], or `null` if the store does not have it.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<StoredTrace?>> find(String requestId);

  /// Gives a maximum of [limit] traces, the most recent first.
  ///
  /// If the store fails, gives a `Fail`.
  Future<Checked<List<StoredTrace>>> recent({int limit = 50});
}

/// Keeps the last [capacity] traces in memory. When the store is full, a new trace removes the oldest trace.
///
/// `cadence dev` uses this store with the default capacity of 1000.
final class RingBufferTraceStore implements TraceStore {
  /// Makes an empty store for [capacity] traces.
  RingBufferTraceStore({this.capacity = 1000});

  /// The maximum number of traces.
  final int capacity;

  // The traces by request id, from the oldest to the most recent.
  final _traces = <String, StoredTrace>{};

  /// The number of traces in the store.
  int get length => _traces.length;

  @override
  Future<Checked<void>> save(StoredTrace trace) async {
    _traces
      ..remove(trace.requestId)
      ..[trace.requestId] = trace;
    while (_traces.length > capacity) {
      _traces.remove(_traces.keys.first);
    }
    return Checked.ok;
  }

  @override
  Future<Checked<StoredTrace?>> find(String requestId) async => Pass(_traces[requestId]);

  @override
  Future<Checked<List<StoredTrace>>> recent({int limit = 50}) async =>
      Pass(_traces.values.toList().reversed.take(limit < 0 ? 0 : limit).toList());
}

/// Gives [value] with each number that is not finite changed into its text. JSON cannot write such a number.
Object? _finite(Object? value) => switch (value) {
  double(isFinite: false) => value.toString(),
  List<Object?>() => [for (final item in value) _finite(item)],
  Map<String, Object?>() => <String, Object?>{
    for (final MapEntry(:key, :value) in value.entries) key: _finite(value),
  },
  Map<Object?, Object?>() => {for (final MapEntry(:key, :value) in value.entries) key: _finite(value)},
  _ => value,
};
