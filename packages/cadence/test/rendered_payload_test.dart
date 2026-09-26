import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

final encoder = ReplyEncoder(CodecRegistry(const [JsonCodec()], fallback: const JsonCodec()));
final strict = ReplyEncoder(encoder.codecs, strictAccept: true);

const html = MediaType('text', 'html');
const csv = MediaType('text', 'csv');

/// The media types that the renderers of [page] made, in order.
final rendered = <String>[];

Rendered page() => Rendered({
  html: () {
    rendered.add('html');
    return Pass(EncodedBody.bytes(utf8.encode('<p>hello</p>')));
  },
  csv: () {
    rendered.add('csv');
    return Pass(EncodedBody.bytes(utf8.encode('a,b'), contentType: 'text/csv; charset=utf-8'));
  },
});

EncodedReply encode(Payload payload, {String? accept, ReplyEncoder? using}) =>
    (using ?? encoder).encode(Reply.ok(payload), accept: AcceptHeader.parse(accept), requestId: 'req_1');

String text(EncodedReply encoded) => utf8.decode(encoded.response.body.bytes!);

void main() {
  setUp(rendered.clear);

  test('Accept chooses the renderer, and only that renderer runs', () {
    final encoded = encode(page(), accept: 'text/csv');
    expect((encoded.response.status, text(encoded)), (200, 'a,b'));
    expect(encoded.response.body.contentType, 'text/csv; charset=utf-8');
    expect(encoded.response.headers.first('vary'), 'Accept');
    expect(rendered, ['csv']);
  });

  test('a body with no content type gets the media type of its renderer', () {
    final encoded = encode(page(), accept: 'text/html');
    expect((encoded.response.body.contentType, text(encoded)), ('text/html', '<p>hello</p>'));
  });

  test('the quality, then the specificity, then the order of the renderers choose', () {
    expect(text(encode(page(), accept: 'text/html; q=0.5, text/csv')), 'a,b');
    expect(text(encode(page(), accept: 'text/*; q=0.9, text/csv; q=0.9')), 'a,b');
    expect(text(encode(page(), accept: 'text/*')), '<p>hello</p>');
    expect(text(encode(page())), '<p>hello</p>');
  });

  test('if Accept agrees with no renderer, the first renderer runs', () {
    expect(text(encode(page(), accept: 'application/json')), '<p>hello</p>');
  });

  test('with strictAccept, no agreement is a 406 that lists the media types of the renderers', () {
    final encoded = encode(page(), accept: 'application/json', using: strict);
    expect(encoded.response.status, 406);
    expect(encoded.issues!.single.kind, isA<NotAcceptable>());
    expect((encoded.issues!.single.kind as NotAcceptable).available, ['text/html', 'text/csv']);
    expect(rendered, isEmpty);
  });

  test('a renderer that fails gives a problem', () {
    final failing = Rendered({html: () => Fail(Issues.single(const Unavailable()))});
    final encoded = encode(failing);
    expect(encoded.response.status, 503);
    expect(encoded.response.body.contentType, 'application/problem+json');
  });

  test('a renderer that throws gives a 500 with no body', () {
    final encoded = encode(Rendered({html: () => throw StateError('broken')}));
    expect(encoded.response.status, 500);
    expect(encoded.response.body.bytes, isEmpty);
    expect(encoded.issues!.single.kind, isA<Unexpected>());
  });

  test('a stream body keeps its stream and its length', () async {
    final encoded = encode(
      Rendered({csv: () => Pass(EncodedBody.stream(Stream.value(utf8.encode('a,b')), length: 3))}),
    );
    final body = encoded.response.body;
    expect((body.contentType, body.length), ('text/csv', 3));
    expect(utf8.decode((await body.stream!.toList()).expand((chunk) => chunk).toList()), 'a,b');
  });

  test('a Rendered payload with no renderer is a 500', () {
    expect(encode(const Rendered({})).response.status, 500);
  });

  test('toString lists the media types', () {
    expect('${page()}', 'Rendered(text/html, text/csv)');
  });
}
