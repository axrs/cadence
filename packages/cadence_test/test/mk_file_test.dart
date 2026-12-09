@TestOn('vm')
library;

import 'dart:convert' hide JsonCodec;
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

typedef Avatar = ({UploadedFile image, String? alt});

Checked<Avatar> readAvatarBody(ObjectReader f) {
  final image = f.required(
    'image',
    const FileUpload(
      maxBytes: 2 << 20,
      types: {'image/png', 'image/jpeg', 'image/webp'},
      image: ImageRule(maxWidth: 4096, maxHeight: 4096),
    ),
  );
  final alt = f.optional('alt', const TextRule(maxLength: 200));
  return f.build(() => (image: image.value, alt: alt.value));
}

Checked<Avatar> readAvatar(RequestReader r) {
  final body = r.body(const ObjectRule(readAvatarBody));
  return r.build(() => body.value);
}

/// Adds each uploaded avatar to the log, and gives a 204.
final class UploadAvatarHandler extends ActionHandler<Avatar> {
  UploadAvatarHandler(this.log);
  final List<Avatar> log;

  @override
  Future<Reply> handle(Avatar incoming, RequestContext ctx) async {
    log.add(incoming);
    return const Reply.noContent();
  }
}

const uploadAvatar = Route<Avatar, List<Avatar>>.of(
  Endpoint<Avatar>(
    name: 'UploadAvatar',
    method: HttpMethod.put,
    path: '/staff/me/avatar',
    incoming: RequestContract<Avatar>(name: 'IncomingUploadAvatar', read: readAvatar, body: .required),
    authentication: .none,
    consumes: {'multipart/form-data'},
    maxBodyBytes: 3 << 20,
    responses: {204: ResponseSpec.empty()},
  ),
  UploadAvatarHandler.new,
);

MkApp<List<Avatar>> appWith(List<Avatar> log) => MkApp(
  routes: [uploadAvatar],
  deps: log,
  codecs: CodecRegistry(const [JsonCodec(), MultipartCodec()], fallback: const JsonCodec()),
);

void main() {
  group('the avatar example', () {
    test('accepts a PNG and gives the handler an UploadedFile', () async {
      final log = <Avatar>[];
      final request = MkRequest.multipart(HttpMethod.put, '/staff/me/avatar', {
        'image': MkFile.png(width: 10, height: 10),
        'alt': 'x',
      });
      expect(await appWith(log).send(request), hasStatus(204));
      final (:image, :alt) = log.single;
      expect(alt, 'x');
      expect((image.sniffedType, image.declaredType, image.filename), ('image/png', 'image/png', 'image.png'));
      expect(imageSize(image.bytes), (10, 10));
    });

    test('rejects a disguised PDF at /body/image', () async {
      final log = <Avatar>[];
      final request = MkRequest.multipart(HttpMethod.put, '/staff/me/avatar', {
        'image': MkFile.disguised(as: 'image/png', actually: 'application/pdf'),
      });
      final response = await appWith(log).send(request);
      expect(response, hasStatus(422));
      expect(response, hasIssue(code: 'cadence.file_type_not_allowed', pointer: '/body/image'));
      expect(response, hasIssue(code: 'cadence.file_type_mismatch', pointer: '/body/image'));
      expect(response, hasIssue(code: 'cadence.invalid_image', pointer: '/body/image'));
      expect(log, isEmpty);
    });

    test('rejects an image over the limits in pixels', () async {
      final request = MkRequest.multipart(HttpMethod.put, '/staff/me/avatar', {
        'image': MkFile.jpeg(width: 5000, height: 10),
      });
      final response = await appWith([]).send(request);
      expect(response, hasIssue(code: 'cadence.too_large', pointer: '/body/image'));
    });
  });

  group('MkRequest.multipart', () {
    group('with files, texts, numbers, lists, JSON and null', () {
      late RawRequest raw;
      late Map<String, Object?> data;
      setUp(() async {
        raw = MkRequest.multipart(HttpMethod.post, '/forms', {
          'file': MkFile.text('a,b\n', filename: 'my "list".csv', type: 'text/csv'),
          'count': 2,
          'tags': ['a', 'b'],
          'json': {'note': 'hi'},
          'none': null,
        }, boundary: 'b0').toRaw().valueOrNull!;
        final bytes = (await raw.body.bytes(limit: 1 << 20)).valueOrNull!;
        data =
            const MultipartCodec().decode(bytes, parameters: const {'boundary': 'b0'}).valueOrNull!
                as Map<String, Object?>;
      });

      test('gives the content type with the boundary', () {
        expect(raw.headers.first('content-type'), 'multipart/form-data; boundary=b0');
      });

      test('encodes a number, a list and JSON, and skips null', () {
        expect((data['count'], data['note']), ('2', 'hi'));
        expect(data['tags'], ['a', 'b']);
        expect(data.containsKey('none'), isFalse);
      });

      test('encodes a file with its name, its type and its bytes', () {
        final file = data['file']! as DataFile;
        expect((file.filename, file.declaredType, utf8.decode(file.bytes!)), ('my "list".csv', 'text/csv', 'a,b\n'));
      });
    });
  });

  group('MkFile', () {
    test('png is a correct PNG that zlib can read', () {
      final png = MkFile.png(width: 3, height: 2).bytes;
      expect(sniffMediaType(png), 'image/png');
      expect(imageSize(png), (3, 2));
      final idat = _chunk(png, 'IDAT');
      expect(zlib.decode(idat), hasLength(2 * (1 + 3 * 3)));
    });

    test('png makes more than one deflate block for a large image', () {
      final png = MkFile.png(width: 200, height: 200).bytes;
      expect(zlib.decode(_chunk(png, 'IDAT')), hasLength(200 * (1 + 200 * 3)));
    });

    for (final (type, sniffed) in [
      ('image/png', 'image/png'),
      ('image/jpeg', 'image/jpeg'),
      ('image/gif', 'image/gif'),
      ('image/webp', 'image/webp'),
      ('application/pdf', 'application/pdf'),
      ('application/zip', 'application/zip'),
      ('application/gzip', 'application/gzip'),
      ('text/csv', 'text/plain'),
      ('application/x-unknown', 'application/octet-stream'),
    ]) {
      test('the sample of $type sniffs as $sniffed', () {
        expect(sniffMediaType(MkFile.sample(type)), sniffed);
      });
    }

    test('disguised declares one type and has the bytes of another', () {
      final file = MkFile.disguised(as: 'image/png', actually: 'application/pdf');
      expect((file.type, file.filename, sniffMediaType(file.bytes)), ('image/png', 'upload.png', 'application/pdf'));
    });

    test('data gives the DataFile of the codec', () {
      final file = MkFile.pdf();
      expect(file.data, DataFile.bytes(file.bytes, filename: 'document.pdf', declaredType: 'application/pdf'));
      expect('$file', 'MkFile("document.pdf", application/pdf, ${file.bytes.length} bytes)');
    });
  });
}

/// Gives the data of the first chunk of the [type] in a PNG.
List<int> _chunk(List<int> png, String type) {
  var at = 8;
  while (at + 8 <= png.length) {
    final length = png[at] << 24 | png[at + 1] << 16 | png[at + 2] << 8 | png[at + 3];
    if (ascii.decode(png.sublist(at + 4, at + 8)) == type) return png.sublist(at + 8, at + 8 + length);
    at += 12 + length;
  }
  return const [];
}
