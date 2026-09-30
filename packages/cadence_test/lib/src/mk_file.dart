/// Files for the multipart requests of a test.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence_contract/cadence_contract.dart';

/// A file part for `MkRequest.multipart`.
///
/// ```dart
/// MkRequest.multipart(HttpMethod.put, '/staff/me/avatar', {'image': MkFile.png(width: 10, height: 10), 'alt': 'x'});
/// ```
final class MkFile {
  /// Makes a file with the [bytes], the [filename] and the declared [type].
  MkFile(List<int> bytes, {this.filename = 'file.bin', this.type = 'application/octet-stream'})
    : bytes = Uint8List.fromList(bytes).asUnmodifiableView();

  /// Makes a correct PNG image with the [width] and the [height]. All the pixels are grey.
  ///
  /// The image data is not compressed. Thus, keep the image small.
  factory MkFile.png({int width = 1, int height = 1, String filename = 'image.png'}) =>
      MkFile(_png(width, height), filename: filename, type: 'image/png');

  /// Makes the header of a JPEG image with the [width] and the [height].
  ///
  /// The file has no image data. It is enough for the sniffer and for `imageSize`, but a decoder rejects it.
  factory MkFile.jpeg({int width = 1, int height = 1, String filename = 'image.jpg'}) =>
      MkFile(_jpeg(width, height), filename: filename, type: 'image/jpeg');

  /// Makes a small PDF document.
  factory MkFile.pdf({String filename = 'document.pdf'}) =>
      MkFile(sample('application/pdf'), filename: filename, type: 'application/pdf');

  /// Makes a text file with the [text] in UTF-8.
  factory MkFile.text(String text, {String filename = 'file.txt', String type = 'text/plain'}) =>
      MkFile(utf8.encode(text), filename: filename, type: type);

  /// Makes a file that declares the type [as], but has the bytes of the type [actually].
  ///
  /// Use it to test that a `FileUpload` rule sniffs the content. For example, a PDF that declares `image/png` must
  /// give `cadence.file_type_mismatch`. See [sample] for the types of [actually].
  factory MkFile.disguised({required String as, required String actually, String? filename}) =>
      MkFile(sample(actually), filename: filename ?? 'upload${_extensions[as] ?? '.bin'}', type: as);

  /// The bytes of the file. You cannot change them.
  final Uint8List bytes;

  /// The name of the file in the request.
  final String filename;

  /// The media type that the request declares.
  final String type;

  /// The `DataFile` that `MultipartCodec` gives for this file. Use it to test a rule without a request.
  DataFile get data => DataFile.bytes(bytes, filename: filename, declaredType: type);

  /// Gives a small sample of bytes with the media [type].
  ///
  /// These types have a sample: `image/png`, `image/jpeg`, `image/gif`, `image/webp`, `application/pdf`,
  /// `application/zip`, `application/gzip` and the `text/*` types. For another type, the sample is bytes that
  /// sniff as `application/octet-stream`.
  static List<int> sample(String type) => switch (type) {
    'image/png' => _png(1, 1),
    'image/jpeg' => _jpeg(1, 1),
    'image/gif' => [...ascii.encode('GIF89a'), 1, 0, 1, 0, 0x80, 0, 0, 0, 0, 0, 0xff, 0xff, 0xff, 0x3b],
    'image/webp' => [
      ...ascii.encode('RIFF'), 22, 0, 0, 0, ...ascii.encode('WEBPVP8X'), 10, 0, 0, 0, //
      0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    ],
    'application/pdf' => ascii.encode(
      '%PDF-1.4\n1 0 obj\n<< /Type /Catalog >>\nendobj\ntrailer\n<< /Root 1 0 R >>\n%%EOF\n',
    ),
    'application/zip' => [0x50, 0x4b, 0x03, 0x04, 0x0a, ...List.filled(25, 0)],
    'application/gzip' => [0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 0xff, 3, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    final text when text.startsWith('text/') => utf8.encode('sample text\n'),
    _ => const [0x00, 0x01, 0x02, 0x03, 0xfe, 0xff],
  };

  static const _extensions = {
    'image/png': '.png',
    'image/jpeg': '.jpg',
    'image/gif': '.gif',
    'image/webp': '.webp',
    'application/pdf': '.pdf',
    'application/zip': '.zip',
    'text/plain': '.txt',
    'text/csv': '.csv',
  };

  @override
  String toString() => 'MkFile("$filename", $type, ${bytes.length} bytes)';
}

/// Makes a PNG with 8-bit RGB pixels, and image data in stored (not compressed) deflate blocks.
List<int> _png(int width, int height) {
  final row = [
    0,
    for (var x = 0; x < width; x++) ...const [0x80, 0x80, 0x80],
  ];
  final raw = [for (var y = 0; y < height; y++) ...row];
  final deflate = <int>[0x78, 0x01];
  var at = 0;
  do {
    final end = (at + 0xffff).clamp(0, raw.length);
    final block = raw.sublist(at, end);
    deflate
      ..add(end == raw.length ? 1 : 0)
      ..addAll(_le16(block.length))
      ..addAll(_le16(~block.length & 0xffff))
      ..addAll(block);
    at = end;
  } while (at < raw.length);
  deflate.addAll(_be32(_adler32(raw)));
  return [
    0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, //
    ..._chunk('IHDR', [..._be32(width), ..._be32(height), 8, 2, 0, 0, 0]),
    ..._chunk('IDAT', deflate),
    ..._chunk('IEND', const []),
  ];
}

List<int> _jpeg(int width, int height) => [
  0xff, 0xd8, //
  0xff, 0xe0, 0x00, 0x10, ...ascii.encode('JFIF'), 0, 1, 1, 0, 0, 1, 0, 1, 0, 0,
  0xff, 0xc0, 0x00, 0x0b, 0x08, ..._be16(height), ..._be16(width), 1, 1, 0x11, 0,
  0xff, 0xd9,
];

List<int> _chunk(String type, List<int> data) {
  final typed = [...ascii.encode(type), ...data];
  return [..._be32(data.length), ...typed, ..._be32(_crc32(typed))];
}

List<int> _be16(int v) => [v >> 8 & 0xff, v & 0xff];
List<int> _be32(int v) => [v >> 24 & 0xff, v >> 16 & 0xff, v >> 8 & 0xff, v & 0xff];
List<int> _le16(int v) => [v & 0xff, v >> 8 & 0xff];

int _crc32(List<int> bytes) {
  var crc = 0xffffffff;
  for (final byte in bytes) {
    crc ^= byte;
    for (var k = 0; k < 8; k++) {
      crc = crc & 1 == 1 ? (crc >> 1) ^ 0xedb88320 : crc >> 1;
    }
  }
  return crc ^ 0xffffffff;
}

int _adler32(List<int> bytes) {
  var a = 1;
  var b = 0;
  for (final byte in bytes) {
    a = (a + byte) % 65521;
    b = (b + a) % 65521;
  }
  return b << 16 | a;
}
