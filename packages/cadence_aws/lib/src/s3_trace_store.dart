/// The trace store of S3.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 's3_client.dart';

/// Keeps the traces of requests in an S3 bucket, for `cadence trace --env` and the explorer.
///
/// The store keeps two objects for each trace:
///
/// - The trace, as JSON at `<prefix>recent/<time>-<id>.json`. The time part goes down as time goes up. Thus a list
///   of the keys gives the most recent traces first.
/// - A pointer to the trace, at `<prefix>by-id/<id>.json`.
///
/// The `<id>` is the base64url text of the request id. The store does not remove old traces. Use a lifecycle rule
/// of the bucket to remove them, for example after seven days. Each method gives a `Fail` for a problem, and does
/// not throw.
final class S3TraceStore implements TraceStore {
  /// Makes the store on the [bucket]. The [prefix] goes before each key, for example `traces/`.
  const S3TraceStore({required this.client, required this.bucket, this.prefix = '', DateTime Function()? clock})
    : _clock = clock;

  /// The client of the root.
  final S3Client client;

  /// The name of the bucket.
  final String bucket;

  /// The text before each key.
  final String prefix;

  final DateTime Function()? _clock;

  // The largest time in milliseconds that the key can hold: the year 2286.
  static const _end = 9999999999999;

  static String _id(String requestId) => base64Url.encode(utf8.encode(requestId)).replaceAll('=', '');

  String _pointerKey(String requestId) => '${prefix}by-id/${_id(requestId)}.json';

  @override
  Future<Checked<void>> save(StoredTrace trace) async {
    final pointed = await _pointer(trace.requestId);
    if (pointed case Fail(:final issues)) return Fail(issues);
    final earlier = pointed.valueOrNull;
    final key = _recentKey(trace.requestId);
    if (await _putJson(key, trace.data) case Fail(:final issues)) return Fail(issues);
    if (await _putJson(_pointerKey(trace.requestId), {'key': key}) case Fail(:final issues)) return Fail(issues);
    if (earlier != null && earlier != key) {
      if (await client.send(bucket, earlier, method: 'DELETE') case Fail(:final issues)) return Fail(issues);
    }
    return Checked.ok;
  }

  /// Gives the key of a new trace of the [requestId]. A newer trace has a key that is earlier in the sort.
  String _recentKey(String requestId) {
    final now = (_clock ?? DateTime.now)().millisecondsSinceEpoch;
    final time = '${_end - now}'.padLeft(13, '0');
    return '${prefix}recent/$time-${_id(requestId)}.json';
  }

  /// Writes the JSON of the [data] to the object of the [key].
  Future<Checked<S3Response>> _putJson(String key, Object? data) => client.send(
    bucket,
    key,
    method: 'PUT',
    headers: const {'content-type': 'application/json'},
    body: utf8.encode(jsonEncode(data)),
  );

  @override
  Future<Checked<StoredTrace?>> find(String requestId) async => switch (await _pointer(requestId)) {
    Fail(:final issues) => Fail(issues),
    Pass(value: null) => const Pass(null),
    Pass(value: final key?) => _read(key),
  };

  @override
  Future<Checked<List<StoredTrace>>> recent({int limit = 50}) async {
    if (limit <= 0) return const Pass([]);
    final List<String> keys;
    switch (await client.list(bucket, prefix: '${prefix}recent/', limit: limit)) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(:final value):
        keys = value;
    }
    final traces = <StoredTrace>[];
    for (final key in keys) {
      switch (await _read(key)) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(value: final trace?):
          traces.add(trace);
        case Pass(value: null):
          break;
      }
    }
    return Pass(traces);
  }

  /// Gives the key of the trace of [requestId], or `null` if the store has no trace for it.
  Future<Checked<String?>> _pointer(String requestId) async {
    switch (await client.send(bucket, _pointerKey(requestId), method: 'GET')) {
      case Fail(:final issues):
        return Fail(issues);
      case Pass(value: S3Response(status: 404)):
        return const Pass(null);
      case Pass(value: final response):
        return Pass(switch (_json(response.bytes)) {
          {'key': final String key} => key,
          _ => null,
        });
    }
  }

  /// Gives the trace at [key], or `null` if the object is not there or is not a trace.
  Future<Checked<StoredTrace?>> _read(String key) async => switch (await client.send(bucket, key, method: 'GET')) {
    Fail(:final issues) => Fail(issues),
    Pass(value: S3Response(status: 404)) => const Pass(null),
    Pass(value: final response) => Pass(StoredTrace.fromData(_json(response.bytes)).valueOrNull),
  };

  static Object? _json(List<int> bytes) {
    try {
      return jsonDecode(utf8.decode(bytes));
    } on FormatException {
      return null;
    }
  }

  @override
  String toString() => 'S3TraceStore($bucket/$prefix)';
}
