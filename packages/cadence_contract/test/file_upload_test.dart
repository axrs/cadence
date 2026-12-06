import 'dart:convert';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

List<int> be32(int v) => [v >> 24 & 0xff, v >> 16 & 0xff, v >> 8 & 0xff, v & 0xff];
List<int> le16(int v) => [v & 0xff, v >> 8 & 0xff];
List<int> le24(int v) => [v & 0xff, v >> 8 & 0xff, v >> 16 & 0xff];
List<int> le32(int v) => [...le16(v & 0xffff), ...le16(v >> 16 & 0xffff)];

List<int> png(int width, int height) => [
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, //
  ...be32(13), ...ascii.encode('IHDR'), ...be32(width), ...be32(height), 8, 6, 0, 0, 0, 0, 0, 0, 0,
];

List<int> jpeg(int width, int height) => [
  0xff, 0xd8, //
  0xff, 0xe0, 0x00, 0x10, ...ascii.encode('JFIF'), 0, 1, 1, 0, 0, 1, 0, 1, 0, 0,
  0xff, 0xc0, 0x00, 0x11, 0x08, height >> 8, height & 0xff, width >> 8, width & 0xff, 3, 1, 0x22, 0, 2, 0x11, 1, 3,
  0x11, 1, 0xff, 0xd9,
];

List<int> gif(int width, int height) => [...ascii.encode('GIF89a'), ...le16(width), ...le16(height), 0, 0, 0];

List<int> webp(String chunk, List<int> body) => [
  ...ascii.encode('RIFF'), ...le32(4 + 8 + body.length), ...ascii.encode('WEBP'), //
  ...ascii.encode(chunk), ...le32(body.length), ...body,
];

List<int> bmp(int width, int height) => [
  ...ascii.encode('BM'), ...le32(54), 0, 0, 0, 0, ...le32(54), //
  ...le32(40), ...le32(width), ...le32(height), 1, 0, 24, 0,
];

final pdf = latin1.encode('%PDF-1.7\n%\xe2\xe3\n1 0 obj\n');

DataFile file(List<int> bytes, {String? type, String? name = 'upload.bin'}) =>
    DataFile.bytes(bytes, filename: name, declaredType: type);

const avatar = FileUpload(
  maxBytes: 1024,
  types: {'image/png', 'image/jpeg', 'image/webp'},
  image: ImageRule(maxWidth: 4096, maxHeight: 2048),
);

void main() {
  group('sniffMediaType', () {
    final cases = <String, List<int>>{
      'image/png': png(1, 1),
      'image/jpeg': jpeg(1, 1),
      'image/gif': gif(1, 1),
      'image/webp': webp('VP8X', List.filled(10, 0)),
      'audio/wav': [...ascii.encode('RIFF'), 0, 0, 0, 0, ...ascii.encode('WAVE')],
      'image/bmp': bmp(1, 1),
      'image/tiff': [0x49, 0x49, 0x2a, 0x00, 8, 0, 0, 0],
      'image/avif': [0, 0, 0, 0x1c, ...ascii.encode('ftypavif')],
      'image/heic': [0, 0, 0, 0x18, ...ascii.encode('ftypheic')],
      'video/quicktime': [0, 0, 0, 0x14, ...ascii.encode('ftypqt  ')],
      'video/mp4': [0, 0, 0, 0x18, ...ascii.encode('ftypisom')],
      'video/webm': [0x1a, 0x45, 0xdf, 0xa3, 0x9f],
      'audio/ogg': ascii.encode('OggS\x00'),
      'audio/mpeg': ascii.encode('ID3\x04'),
      'application/pdf': pdf,
      'application/zip': [0x50, 0x4b, 0x03, 0x04, 0x14, 0],
      'application/gzip': [0x1f, 0x8b, 8, 0],
      'text/plain': utf8.encode('name,price\r\nTea,4.50\tcafé\n'),
      'application/octet-stream': [0x00, 0x01, 0x02, 0xff],
    };
    for (final MapEntry(key: type, value: bytes) in cases.entries) {
      test('finds $type', () => expect(sniffMediaType(bytes), type));
    }

    test('an ftyp box with a brand that is not ASCII does not throw, and an upload does not give a 500', () {
      const bytes = [0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 0xE2, 0x80, 0x99, 0x41, 1, 2, 3, 4];
      expect(sniffMediaType(bytes), isA<String>());
      final parsed = const FileUpload(maxBytes: 1000, types: {'video/mp4'}).parse(
        DataFile.bytes(bytes, declaredType: 'video/mp4'),
      );
      expect(parsed.issuesOrNull ?? const <Issue>[], everyElement(predicate<Issue>((issue) => issue.status < 500)));
    });

    test('a text with a control character is not text', () {
      expect(sniffMediaType(utf8.encode('abc\x00def')), 'application/octet-stream');
      expect(sniffMediaType([0x61, 0xc3]), 'application/octet-stream');
    });

    test('a long text can have a character cut at the end of the sample', () {
      final text = utf8.encode('${'a' * 4095}é and more');
      expect(sniffMediaType(text), 'text/plain');
    });

    test('an SVG is text', () {
      expect(sniffMediaType(utf8.encode('<svg xmlns="http://www.w3.org/2000/svg"/>')), 'text/plain');
    });
  });

  group('imageSize', () {
    for (final (name, bytes, size) in <(String, List<int>, (int, int))>[
      ('PNG', png(640, 480), (640, 480)),
      ('JPEG', jpeg(1920, 1080), (1920, 1080)),
      ('GIF', gif(300, 200), (300, 200)),
      ('BMP with a negative height', bmp(10, -20), (10, 20)),
      ('WebP VP8X', webp('VP8X', [0, 0, 0, 0, ...le24(799), ...le24(599)]), (800, 600)),
      ('WebP VP8', webp('VP8 ', [0, 0, 0, 0x9d, 0x01, 0x2a, ...le16(320), ...le16(240)]), (320, 240)),
      ('WebP VP8L', webp('VP8L', [0x2f, ...le32(99 | 49 << 14), 0, 0, 0, 0, 0]), (100, 50)),
    ]) {
      test('reads the size from the header of a $name', () {
        expect(imageSize(bytes), size);
      });
    }

    for (final (name, bytes) in <(String, List<int>)>[
      ('a cut PNG', png(640, 480).sublist(0, 20)),
      ('a PNG with a width of zero', png(0, 480)),
      ('a JPEG with no frame', [0xff, 0xd8, 0xff, 0xd9]),
      ('a JPEG with a bad marker', [0xff, 0xd8, 0x00, 0x00, 0x00]),
      ('a WebP VP8 with no start code', webp('VP8 ', List.filled(10, 0))),
      ('a PDF', pdf),
    ]) {
      test('gives null for $name', () {
        expect(imageSize(bytes), isNull);
      });
    }
  });

  group('FileUpload', () {
    test('gives an UploadedFile with the sniffed type', () {
      final uploaded = avatar.parse(file(png(64, 64), type: 'image/png', name: 'me.png')).valueOrNull!;
      expect(uploaded.sniffedType, 'image/png');
      expect(uploaded.declaredType, 'image/png');
      expect(uploaded.filename, 'me.png');
      expect(uploaded.length, png(64, 64).length);
      expect(uploaded.bytes, png(64, 64));
    });

    test('accepts the Windows aliases of ZIP and CSV, and an MP3 with no ID3 tag', () {
      const documents = FileUpload(maxBytes: 1024, types: {'application/zip', 'text/csv', 'audio/mpeg'});
      final zip = documents.parse(file([0x50, 0x4b, 0x03, 0x04, 0, 0], type: 'application/x-zip-compressed'));
      expect(zip.valueOrNull?.sniffedType, 'application/zip');
      final csv = documents.parse(file(utf8.encode('a,b\n1,2\n'), type: 'application/vnd.ms-excel'));
      expect(csv.valueOrNull?.sniffedType, 'text/csv');
      final mp3 = documents.parse(file([0xff, 0xfb, 0x90, 0x64, 0, 0], type: 'audio/mp3'));
      expect(mp3.valueOrNull?.sniffedType, 'audio/mpeg');
    });

    test('the MPEG frame sync does not take an AAC stream or a JPEG for MP3', () {
      expect(sniffMediaType([0xff, 0xf1, 0x50, 0x80]), 'application/octet-stream', reason: 'AAC has the layer 00');
      expect(sniffMediaType([0xff, 0xd8, 0xff, 0xe0]), 'image/jpeg');
      expect(sniffMediaType([0xff, 0xf3, 0x44, 0xc4]), 'audio/mpeg', reason: 'MPEG 2 layer III');
    });

    test('an Excel file that is not text keeps its declared type', () {
      const sheets = FileUpload(maxBytes: 1024, types: {'application/vnd.ms-excel', 'application/octet-stream'});
      final xls = sheets.parse(
        file([0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1], type: 'application/vnd.ms-excel'),
      );
      expect(xls.valueOrNull?.sniffedType, 'application/octet-stream');
    });

    test('openRead gives the bytes each time', () async {
      final uploaded = avatar.parse(file(png(1, 1))).valueOrNull!;
      expect(await uploaded.openRead().expand((chunk) => chunk).toList(), png(1, 1));
      expect(await uploaded.openRead().expand((chunk) => chunk).toList(), png(1, 1));
    });

    test('rejects a disguised PDF with every issue', () {
      final issues = avatar.parse(file(pdf, type: 'image/png')).issuesOrNull!;
      expect(issues.map((i) => i.code), [
        'cadence.file_type_not_allowed',
        'cadence.file_type_mismatch',
        'cadence.invalid_image',
      ]);
      expect(issues.first.params, {
        'received': 'application/pdf',
        'allowed': ['image/jpeg', 'image/png', 'image/webp'],
      });
      expect(issues.elementAt(1).params, {'declared': 'image/png', 'sniffed': 'application/pdf'});
      expect(issues.status, 422);
    });

    test('an empty file is too small, and has no other issue', () {
      final issues = avatar.parse(file(const [], type: 'image/png')).issuesOrNull!;
      expect(issues.single.code, 'cadence.too_small');
      expect(issues.single.params, {'measure': 'bytes', 'limit': 1, 'inclusive': true});
    });

    test('a file over maxBytes gives 413', () {
      const small = FileUpload(maxBytes: 10, types: {'image/png'});
      final issues = small.parse(file(png(1, 1))).issuesOrNull!;
      expect(issues.single.code, 'cadence.payload_too_large');
      expect(issues.single.params, {'limit': 10});
      expect(issues.status, 413);
    });

    test('an image over the limits is too large in pixels', () {
      final issues = avatar.parse(file(jpeg(5000, 3000), type: 'image/jpeg')).issuesOrNull!;
      expect(issues.map((i) => i.params), [
        {'measure': 'pixels', 'limit': 4096, 'inclusive': true},
        {'measure': 'pixels', 'limit': 2048, 'inclusive': true},
      ]);
    });

    test('an allowed image without an image header is invalid', () {
      final broken = file([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0], type: 'image/png');
      expect(avatar.parse(broken).issuesOrNull!.single.code, 'cadence.invalid_image');
    });

    test('a missing or general declared type is not a mismatch', () {
      expect(avatar.parse(file(png(1, 1))).isPass, isTrue);
      expect(avatar.parse(file(png(1, 1), type: 'application/octet-stream')).isPass, isTrue);
    });

    test('the declared type ignores the case and the parameters, and image/jpg is image/jpeg', () {
      expect(avatar.parse(file(png(1, 1), type: 'IMAGE/PNG; q=1')).isPass, isTrue);
      expect(avatar.parse(file(jpeg(1, 1), type: 'image/jpg')).isPass, isTrue);
    });

    test('an unknown binary is not allowed, but is not a mismatch', () {
      const any = FileUpload(maxBytes: 100, types: {'image/png'});
      final issues = any.parse(file(const [0, 1, 2], type: 'application/x-thing')).issuesOrNull!;
      expect(issues.single.code, 'cadence.file_type_not_allowed');
    });

    test('a text file takes its declared text type', () {
      const csv = FileUpload(maxBytes: 100, types: {'text/csv'});
      final uploaded = csv.parse(file(utf8.encode('a,b\n1,2\n'), type: 'text/csv')).valueOrNull!;
      expect(uploaded.sniffedType, 'text/csv');
      expect(csv.parse(file(utf8.encode('a,b\n'), type: 'image/svg+xml')).issuesOrNull!.map((i) => i.code), [
        'cadence.file_type_not_allowed',
        'cadence.file_type_mismatch',
      ]);
    });

    test('a ZIP file takes its declared container type', () {
      const docx = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
      const rule = FileUpload(maxBytes: 100, types: {docx});
      expect(rule.parse(file(const [0x50, 0x4b, 0x03, 0x04, 0], type: docx)).valueOrNull!.sniffedType, docx);
    });

    test('empty types accept no file', () {
      const none = FileUpload(maxBytes: 100, types: {});
      expect(none.parse(file(png(1, 1))).issuesOrNull!.single.code, 'cadence.file_type_not_allowed');
    });

    test('a value that is not a file in memory is a type mismatch', () {
      expect(avatar.parse('text').issuesOrNull!.single.code, 'cadence.type_mismatch');
      final streamed = DataFile.stream(Stream.value(png(1, 1)));
      expect(avatar.parse(streamed).issuesOrNull!.single.params, {'expected': 'bytes', 'received': 'bytes'});
    });

    test('the issues get the pointer of the field', () {
      final issues = avatar
          .parse(file(pdf, type: 'image/png'))
          .issuesOrNull!
          .prefixed(const FieldKey('image'))
          .under(.body);
      expect(issues.map((i) => i.pointer).toSet(), {'/body/image'});
    });

    test('describes the file', () {
      expect(avatar.describe().toData(), {
        'type': 'file',
        'constraints': {
          'maxBytes': 1024,
          'types': ['image/jpeg', 'image/png', 'image/webp'],
          'maxWidth': 4096,
          'maxHeight': 2048,
        },
      });
    });
  });

  group('UploadedFile', () {
    for (final (name, filename, cleaned) in <(String, String?, String?)>[
      ('keeps a plain name', 'photo.png', 'photo.png'),
      ('removes a relative path', '../../etc/passwd', 'passwd'),
      ('removes a Windows path', r'C:\Users\me\photo.png', 'photo.png'),
      ('removes control characters and the spaces at the ends', ' tab\tand\nline.png ', 'tabandline.png'),
      ('removes a mark of the text direction', 'evil\u202egnp.exe', 'evilgnp.exe'),
      ('removes the separators of lines and paragraphs', 'a\u061cb\u2028c\u2029.png', 'abc.png'),
      ('gives null for ..', '..', null),
      ('gives null for a folder', 'dir/', null),
      ('gives null for an empty name', '', null),
      ('gives null for null', null, null),
    ]) {
      test('cleanFilename $name', () {
        expect(UploadedFile.cleanFilename(filename), cleaned);
      });
    }

    test('cuts the filename to 255 bytes without a cut character', () {
      final long = UploadedFile.cleanFilename('${'a' * 254}éb')!;
      expect(long, 'a' * 254);
      expect(UploadedFile.cleanFilename('é' * 200)!.length, 127);
    });

    test('has equality and a short toString', () {
      final a = UploadedFile(const [1, 2], sniffedType: 'image/png', filename: 'a.png');
      expect(a, UploadedFile(const [1, 2], sniffedType: 'image/png', filename: 'a.png'));
      expect(a.hashCode, UploadedFile(const [1, 2], sniffedType: 'image/png', filename: 'a.png').hashCode);
      expect(a, isNot(UploadedFile(const [1, 3], sniffedType: 'image/png', filename: 'a.png')));
      expect('$a', 'UploadedFile("a.png", image/png, 2 bytes)');
      expect(() => a.bytes[0] = 9, throwsUnsupportedError);
    });
  });
}
