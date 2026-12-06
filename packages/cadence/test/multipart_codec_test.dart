import 'dart:convert' hide JsonCodec;
import 'dart:typed_data';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_handler.dart';

const codec = MultipartCodec();
const boundary = '----x';

/// A part with the [headers] and the [content].
String part(List<String> headers, String content) => '--$boundary\r\n${headers.join('\r\n')}\r\n\r\n$content\r\n';

Uint8List body(List<String> parts, {String end = '--$boundary--\r\n'}) =>
    Uint8List.fromList(utf8.encode('${parts.join()}$end'));

Checked<Object?> decode(Uint8List bytes, {String? boundaryValue = boundary, MultipartCodec with_ = codec}) =>
    with_.decode(bytes, parameters: {'boundary': ?boundaryValue});

String? codeOf(Checked<Object?> checked) => checked.issuesOrNull?.single.code;

/// Each body that is not correct, with its name.
List<(String, Checked<Object?> Function())> malformedBodies() {
  final good = part(['Content-Disposition: form-data; name="a"'], 'x');
  return [
    ('no boundary parameter', () => decode(body([good]), boundaryValue: null)),
    ('a boundary that is too long', () => decode(body([good]), boundaryValue: 'b' * 71)),
    ('no delimiter', () => decode(Uint8List.fromList(utf8.encode('just text')))),
    ('no close delimiter', () => decode(body([good], end: ''))),
    (
      'no Content-Disposition',
      () => decode(
        body([
          part(['Content-Type: text/plain'], 'x'),
        ]),
      ),
    ),
    (
      'no name',
      () => decode(
        body([
          part(['Content-Disposition: form-data; filename="a"'], 'x'),
        ]),
      ),
    ),
    (
      'an attachment',
      () => decode(
        body([
          part(['Content-Disposition: attachment; name="a"'], 'x'),
        ]),
      ),
    ),
    (
      'text that is not UTF-8',
      () => decode(
        Uint8List.fromList([
          ...utf8.encode('--$boundary\r\nContent-Disposition: form-data; name="a"\r\n\r\n'),
          0xff,
          ...utf8.encode('\r\n--$boundary--'),
        ]),
      ),
    ),
  ];
}

/// Reads a body of a count and a name.
Checked<({int count, String name})> readBody(ObjectReader f) {
  final count = f.required('count', const Integer(min: 1));
  final name = f.required('name', const TextRule());
  return f.build(() => (count: count.value, name: name.value));
}

/// Builds an app with one route that reads a multipart body of a count and a name.
App<String, String> tagApp() => App.build<String, String>(
  routes: [
    Route.of(
      Endpoint<String>(
        name: 'CreateTag',
        method: HttpMethod.post,
        path: '/tags',
        incoming: RequestContract<String>(
          name: 'IncomingCreateTag',
          body: .required,
          read: (r) {
            final body = r.body(const ObjectRule(readBody));
            return r.build(() => '${body.value.name}:${body.value.count}');
          },
        ),
        authentication: .none,
        idempotency: const Idempotency.notApplicable(reason: 'test'),
        consumes: const {'multipart/form-data'},
        responses: const {},
      ),
      (deps) => FakeHandler(deps),
    ),
  ],
  root: 'root',
  codecs: CodecRegistry(const [JsonCodec(), MultipartCodec()], fallback: const JsonCodec()),
).valueOrNull!;

/// Makes a multipart POST to `/tags` with the [parts].
RawRequest tagPost(List<String> parts) => RawRequest(
  method: HttpMethod.post,
  uri: Uri.parse('/tags'),
  headers: Headers.of({'content-type': 'multipart/form-data; boundary="$boundary"'}),
  body: RequestBody.bytes(body(parts)),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

void main() {
  test('the avatar example gives a file and a text', () {
    final decoded =
        decode(
              body([
                part([
                  'Content-Disposition: form-data; name="image"; filename="me.png"',
                  'Content-Type: image/png',
                ], 'PNGDATA'),
                part(['Content-Disposition: form-data; name="alt"'], 'Me at the beach'),
              ]),
            ).valueOrNull!
            as Map<String, Object?>;
    final image = decoded['image']! as DataFile;
    expect((image.filename, image.declaredType, utf8.decode(image.bytes!)), ('me.png', 'image/png', 'PNGDATA'));
    expect(decoded['alt'], 'Me at the beach');
  });

  test('repeated names give a list, and a json part is merged', () {
    final decoded =
        decode(
              body([
                part(['Content-Disposition: form-data; name="tag"'], 'a'),
                part(['content-disposition: FORM-DATA; name=tag'], 'b'),
                part(['Content-Disposition: form-data; name="tag"'], 'c'),
                part(['Content-Disposition: form-data; name="json"', 'Content-Type: application/json'], '{"count":2}'),
              ]),
            ).valueOrNull!
            as Map<String, Object?>;
    expect(decoded['tag'], ['a', 'b', 'c']);
    expect(decoded['count'], 2);
  });

  test('a file without a type is application/octet-stream, and the filename decodes %22, %0D and %0A', () {
    final decoded =
        decode(
              body([
                part(['Content-Disposition: form-data; name="file"; filename="a %22b%22%0D%0a.txt"'], ''),
              ]),
            ).valueOrNull!
            as Map<String, Object?>;
    final file = decoded['file']! as DataFile;
    expect((file.filename, file.declaredType), ('a "b"\r\n.txt', 'application/octet-stream'));
    expect(file.bytes, isEmpty);
  });

  test('a name and a filename in UTF-8 keep their text, and a backslash is not an escape', () {
    final decoded =
        decode(
              body([
                part(['Content-Disposition: form-data; name="café"'], 'x'),
                part([r'Content-Disposition: form-data; name="f"; filename="C:\dir\naïve 日本.txt"'], ''),
              ]),
            ).valueOrNull!
            as Map<String, Object?>;
    expect(decoded.keys, ['café', 'f']);
    expect((decoded['f']! as DataFile).filename, r'C:\dir\naïve 日本.txt');
  });

  test('a header block that is not UTF-8 is Latin-1', () {
    final bytes = Uint8List.fromList([
      ...utf8.encode('--$boundary\r\nContent-Disposition: form-data; name="caf'),
      0xe9,
      ...utf8.encode('"\r\n\r\nx\r\n--$boundary--\r\n'),
    ]);
    expect((decode(bytes).valueOrNull! as Map<String, Object?>).keys, ['café']);
  });

  test('an empty file input of a browser is absent, so an optional file field has no value', () {
    final decoded =
        decode(
              body([
                part(['Content-Disposition: form-data; name="title"'], 'Holiday'),
                part([
                  'Content-Disposition: form-data; name="photo"; filename=""',
                  'Content-Type: application/octet-stream',
                ], ''),
              ]),
            ).valueOrNull!
            as Map<String, Object?>;
    expect(decoded, {'title': 'Holiday'});
  });

  test('a json part deeper than the limit of the JSON codec is malformed', () {
    final deep = '${'[' * 100000}${']' * 100000}';
    final json = ['Content-Disposition: form-data; name="json"', 'Content-Type: application/json'];
    expect(codeOf(decode(body([part(json, deep)]))), 'cadence.malformed');
    final allowed = '${'[' * JsonCodec.maxDepth}${']' * JsonCodec.maxDepth}';
    expect(decode(body([part(json, allowed)])), isA<Pass<Object?>>());
    expect(codeOf(decode(body([part(json, '{"a":')]))), 'cadence.malformed');
  });

  test('a preamble, an epilogue and a part with CRLF in its content are allowed', () {
    final bytes = Uint8List.fromList(
      utf8.encode(
        'preamble\r\n${part(['Content-Disposition: form-data; name="note"'], 'line 1\r\nline 2')}--$boundary--\r\nepilogue',
      ),
    );
    expect((decode(bytes).valueOrNull! as Map)['note'], 'line 1\r\nline 2');
  });

  for (final (name, decoded) in malformedBodies()) {
    test('a body with $name is malformed', () {
      expect(codeOf(decoded()), 'cadence.malformed');
    });
  }

  test('a JSON part that is not correct is malformed with the format json', () {
    final json = decode(
      body([
        part(['Content-Disposition: form-data; name="json"', 'Content-Type: application/json'], '{'),
      ]),
    );
    expect(json.issuesOrNull!.single.kind, isA<Malformed>().having((kind) => kind.format, 'format', 'json'));
  });

  test('a body larger than the limit gives 413', () {
    final one = part(['Content-Disposition: form-data; name="a"'], 'x');
    const small = MultipartCodec(maxBytes: 64, maxParts: 2, maxHeaderBytes: 60);
    expect(codeOf(decode(body([one, one, one, one]), with_: small)), 'cadence.payload_too_large');
  });

  test('more parts than the limit give 400', () {
    final one = part(['Content-Disposition: form-data; name="a"'], 'x');
    expect(codeOf(decode(body([one, one, one]), with_: const MultipartCodec(maxParts: 2))), 'cadence.too_large');
  });

  test('headers of a part larger than the limit are malformed', () {
    final long = part(['Content-Disposition: form-data; name="a"', 'X-Long: ${'y' * 80}'], 'x');
    expect(codeOf(decode(body([long]), with_: const MultipartCodec(maxHeaderBytes: 60))), 'cadence.malformed');
  });

  test('the codec decodes only, and its text parts use Coercion.fromText', () {
    expect((codec.canDecode, codec.canEncode, codec.textOnly), (true, false, true));
    expect(codec.encode({}).issuesOrNull!.single.code, 'cadence.unexpected');
    expect(codec.mediaType, MediaType.multipart);
  });

  group('in an app', () {
    test('the engine gives the boundary to the codec, and a text part can be a number', () async {
      final ok = await tagApp().handle(
        tagPost([
          part(['Content-Disposition: form-data; name="name"'], 'sale'),
          part(['Content-Disposition: form-data; name="count"'], '3'),
        ]),
      );
      expect(ok.response.status, 204);
    });

    test('a text part that is not a number gives 422', () async {
      final bad = await tagApp().handle(
        tagPost([
          part(['Content-Disposition: form-data; name="count"'], 'zero'),
        ]),
      );
      expect(bad.response.status, 422);
    });
  });
}
