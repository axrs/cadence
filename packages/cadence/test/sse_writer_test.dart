import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// The helpers of the tests.
abstract final class SseWriterTest {
  /// The encoder of the responses, with JSON only.
  static final encoder = ReplyEncoder(CodecRegistry([const JsonCodec()], fallback: const JsonCodec()));
}

/// A price change, with the fields of its event.
final class _PriceChanged implements SseEvent {
  const _PriceChanged(this.eventId, this.cents, {this.eventType = 'price', this.retry});

  @override
  final String eventId;

  final int cents;

  @override
  final String? eventType;

  @override
  final Duration? retry;

  static const contract = Contract<_PriceChanged>(name: 'PriceChanged', schema: ObjectRule(_read), toData: _toData);

  static Checked<_PriceChanged> _read(ObjectReader r) {
    final id = r.required('id', const TextRule());
    final cents = r.required('cents', const Integer(min: 0));
    return r.build(() => _PriceChanged(id(), cents()));
  }

  static Map<String, Object?> _toData(_PriceChanged value) => {'id': value.eventId, 'cents': value.cents};
}

Future<(String, String)> _encode(List<Checked<_PriceChanged>> items, {String accept = 'text/event-stream'}) async {
  final encoded = SseWriterTest.encoder.encode(
    Reply.ok(StreamedPayload(_PriceChanged.contract, Stream.fromIterable(items))),
    accept: AcceptHeader.parse(accept),
    requestId: 'req_1',
  );
  final body = encoded.response.body;
  final bytes = body.bytes ?? [for (final chunk in await body.stream!.toList()) ...chunk];
  return (body.contentType ?? '', utf8.decode(bytes));
}

void main() {
  test('Accept text/event-stream gives one event for each item, with its id, name and retry time', () async {
    final (type, text) = await _encode([
      const Pass(_PriceChanged('evt_1', 100)),
      const Pass(_PriceChanged('evt_2', 120, eventType: null, retry: Duration(seconds: 3))),
    ]);
    expect(type, 'text/event-stream');
    expect(
      text,
      'id: evt_1\nevent: price\ndata: {"id":"evt_1","cents":100}\n\n'
      'id: evt_2\nretry: 3000\ndata: {"id":"evt_2","cents":120}\n\n',
    );
  });

  test('a line break in the id or the name does not start a new field', () async {
    final (_, text) = await _encode([const Pass(_PriceChanged('evt\n1', 1, eventType: 'a\r\nb'))]);
    expect(text, startsWith('id: evt 1\nevent: a  b\n'));
  });

  test('an item that is not an SseEvent has only its data line', () async {
    const writer = SseWriter();
    expect(writer.item({'a': 1}).map(utf8.decode).valueOrNull, 'data: {"a":1}\n\n');
  });

  test('a Fail item ends the stream with the event error and the problem', () async {
    final (_, text) = await _encode([
      const Pass(_PriceChanged('evt_1', 100)),
      Fail(Issues.single(const NotFound('price', 'evt_2'))),
      const Pass(_PriceChanged('evt_3', 100)),
    ]);
    expect(text.split('\n\n'), hasLength(3));
    final [_, error, rest] = text.split('\n\n');
    expect(error, startsWith('event: error\ndata: '));
    final problem = jsonDecode(error.substring('event: error\ndata: '.length)) as Map<String, Object?>;
    expect((problem['status'], problem['requestId'], rest), (404, 'req_1', ''));
  });

  test('NDJSON stays the default, with no fields of the event', () async {
    final (type, text) = await _encode([const Pass(_PriceChanged('evt_1', 100))], accept: '*/*');
    expect((type, text), ('application/x-ndjson', '{"id":"evt_1","cents":100}\n'));
  });
}
