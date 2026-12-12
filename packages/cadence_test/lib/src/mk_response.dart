/// The response that a test gets, with its decoded Data, its issues and its trace.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'mk_server_event.dart';

/// A response of the app in a test: the [status], the [headers], the decoded [data], the [issues] and the [trace].
///
/// Make it with [MkResponse.read]. The body is read one time, so each getter is synchronous.
final class MkResponse {
  MkResponse._(
    this.response, {
    required this.trace,
    required this.bytes,
    required CodecRegistry codecs,
    required this.effects,
    required this.namespace,
  }) : _codecs = codecs;

  /// Reads the body of [handled], and makes the response.
  ///
  /// The [codecs] decode the body. The default is JSON only. Give the codecs of the app. The [namespace] is the
  /// namespace of the app. Give it, so that `hasIssue(code:)` reads the codes of the framework as the client sees
  /// them.
  static Future<MkResponse> read(
    Handled handled, {
    CodecRegistry? codecs,
    String namespace = Problem.defaultNamespace,
  }) async {
    final body = handled.response.body;
    final List<int> bytes;
    if (body.stream case final stream?) {
      bytes = [for (final chunk in await stream.toList()) ...chunk];
    } else {
      bytes = body.bytes ?? const [];
    }
    return MkResponse._(
      handled.response,
      trace: handled.trace,
      bytes: Uint8List.fromList(bytes),
      codecs: codecs ?? CodecRegistry(const [JsonCodec()], fallback: const JsonCodec()),
      effects: handled.effects,
      namespace: namespace,
    );
  }

  /// The namespace of the codes of the framework that the client sees, for example `shop` for `shop.not_found`.
  final String namespace;

  /// The response that the app gave. The body of a stream is in [bytes].
  final RawResponse response;

  /// The path of the request through the decision diagram.
  final DecisionTrace trace;

  /// The bytes of the body.
  final Uint8List bytes;

  /// The effects that the handler recorded, with their delivery and their state, in the sequence of the records.
  ///
  /// Match them with `isRecordedEffect`. The state of an eager effect or an `afterCommit` effect changes when the
  /// work after the response runs.
  final List<SettledEffect> effects;

  final CodecRegistry _codecs;

  /// The status.
  int get status => response.status;

  /// The headers that the handler and the engine set. These do not include the headers of the body.
  ///
  /// Use [allHeaders] to see each header that a client gets, with `Content-Type` and `Content-Length`.
  Headers get headers => response.headers;

  /// Each header that a client gets: [headers], and the headers of the body.
  ///
  /// The headers of the body are:
  ///
  /// - `Content-Type`, as the adapters decide it with `EncodedBody.contentTypeFor`.
  /// - `Content-Encoding`, if the body is compressed.
  /// - `Content-Length`, if the length of the body is known. A stream with no known length has none, because a server
  ///   sends it with chunked transfer encoding.
  Headers get allHeaders {
    final body = response.body;
    var all = response.headers.reset('content-type');
    if (body.contentTypeFor(response.headers.first('content-type')) case final type?) {
      all = all.add('content-type', type);
    }
    if (body.contentEncoding case final encoding?) all = all.add('content-encoding', encoding);
    if (body.length case final length?) all = all.add('content-length', length);
    return all;
  }

  /// The media type of the body, or `null` if the body has no `Content-Type`.
  MediaType? get contentType => switch (response.body.contentType) {
    final type? => MediaType.tryParse(type),
    null => null,
  };

  /// The body, decoded with the codec of its `Content-Type`.
  ///
  /// If the body is empty, the result is `Pass(null)`. If no codec decodes the body, the result is a `Fail`.
  Checked<Object?> get decoded {
    if (bytes.isEmpty) return const Pass(null);
    final type = response.body.contentType;
    return _codecs
        .forContentType(type)
        .andThen((codec) => codec.decode(bytes, charset: contentType?.parameters['charset']));
  }

  /// The Data of the body, or `null` if the body is empty or does not decode. Use [decoded] to see the issues.
  Object? get data => decoded.valueOrNull;

  /// Parses the Data of the body with the public [contract]. A body that does not decode gives a `Fail`.
  Checked<T> as<T>(Contract<T> contract) => decoded.andThen((data) => contract.parse(data));

  /// Each Server-Sent Event of a `text/event-stream` body, in order, with the event `error` last if there is one.
  ///
  /// A body of another type, or an event whose data is not JSON, gives a `Fail`.
  Checked<List<MkServerEvent>> get events {
    if (contentType?.essence != 'text/event-stream') {
      return Fail(
        Issues.single(
          Unexpected(StateError('The body is not text/event-stream: ${response.body.contentType ?? 'no type'}.')),
        ),
      );
    }
    return MkServerEvent.parse(utf8.decode(bytes));
  }

  /// The Data of each item of an NDJSON stream or of Server-Sent Events, in order, with the problem item last if
  /// there is one.
  ///
  /// For Server-Sent Events, the item is the data of each event, and the event `error` is the problem item
  /// `{"$problem": …}`. A body of another type, or an item that is not JSON, gives a `Fail`.
  Checked<List<Object?>> get streamData => switch (contentType?.essence) {
    'text/event-stream' => events.map(
      (all) => [
        for (final MkServerEvent(:event, :data) in all) event == 'error' ? {SequenceCodec.problemKey: data} : data,
      ],
    ),
    'application/x-ndjson' => _ndjsonItems(utf8.decode(bytes)),
    _ => Fail(
      Issues.single(
        Unexpected(StateError('The body is not NDJSON: ${response.body.contentType ?? 'no content type'}.')),
      ),
    ),
  };

  /// Gives the JSON value of each line of the NDJSON [text]. If a line is not JSON, returns a `Fail`.
  static Checked<List<Object?>> _ndjsonItems(String text) {
    final items = <Object?>[];
    for (final line in const LineSplitter().convert(text)) {
      switch (const JsonCodec().decode(utf8.encode(line))) {
        case Pass(:final value):
          items.add(value);
        case Fail(:final issues):
          return Fail(issues);
      }
    }
    return Pass(items);
  }

  /// Parses each item of an NDJSON stream or of Server-Sent Events with the public [contract]. The problem item is not an item.
  ///
  /// The result is a `Fail` with the issues of each item that does not parse, or of a body that is not NDJSON.
  Checked<List<T>> items<T>(Contract<T> contract) => streamData.andThen((data) {
    final values = <T>[];
    final issues = <Issue>[];
    for (final (index, item) in data.indexed) {
      if (item case {SequenceCodec.problemKey: _}) continue;
      switch (contract.parse(item)) {
        case Pass(:final value):
          values.add(value);
        case Fail(issues: final found):
          issues.addAll(found.prefixed(ItemIndex(index)));
      }
    }
    return switch (Issues.tryOf(issues)) {
      final found? => Fail(found),
      null => Pass(values),
    };
  });

  /// The problem that ended a stream, or `Pass(null)` if the stream ended with no problem.
  ///
  /// For NDJSON, it is the Data of `$problem` in the last line. For Server-Sent Events, it is the data of the event
  /// `error`. For CSV, it is `{"issues": [{"code": …}],
  /// "requestId": …}` from the last row `#error,code,requestId`. Each other body gives a `Fail`.
  Checked<Object?> get streamProblem {
    if (contentType?.essence == 'text/csv') {
      final rows = const LineSplitter().convert(utf8.decode(bytes));
      final cells = rows.isEmpty ? const <String>[] : rows.last.split(',');
      if (cells case ['#error', final code, final requestId]) {
        return Pass({
          'issues': [
            {'code': code},
          ],
          'requestId': requestId,
        });
      }
      return const Pass(null);
    }
    return streamData.map(
      (data) => data.lastOrNull is Map<String, Object?> ? (data.last! as Map)[SequenceCodec.problemKey] : null,
    );
  }

  /// The issues of a problem response, in their public form, or `null` if the response is not a problem.
  ///
  /// The issues come from the trace: they are the issues of the node that ended the request. Thus the kinds are
  /// typed, for example `NotFound`. The problem body has the same issues. An internal issue is `cadence.internal`,
  /// as the client sees it. Read the full issues in the [trace].
  Issues? get issues {
    if (status < 400) return null;
    for (final step in trace.steps.reversed) {
      if (step case NodeVisited(:final node, :final issues?) when node == trace.terminalNode) return issues.public;
    }
    return null;
  }

  /// The body as UTF-8 text.
  ///
  /// A byte sequence that is not correct UTF-8 becomes the character U+FFFD. This getter does not throw.
  String get text => utf8.decode(bytes, allowMalformed: true);

  /// The maximum number of characters of a problem body that [toString] shows.
  static const _shown = 200;

  /// Gives the status, the content type and the size of the body.
  ///
  /// If the body is a problem in a text format, for example `application/problem+json`, the result also shows the
  /// start of the body, on one line.
  @override
  String toString() {
    final type = response.body.contentType;
    final summary = 'MkResponse($status, ${type ?? 'no content type'}, ${bytes.length} bytes)';
    final problem = switch (contentType) {
      MediaType(type: 'application', :final subtype, suffix: 'json' || 'xml') => subtype.startsWith('problem+'),
      _ => false,
    };
    if (!problem) return summary;
    final body = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return '$summary: ${body.length > _shown ? '${body.substring(0, _shown)}…' : body}';
  }
}
