/// The rule for a file in a multipart request, and the file that the handler gets.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../checked.dart';
import '../data_values.dart';
import '../issue.dart';
import '../issue_kind.dart';
import '../issues.dart';
import '../schema.dart';
import 'rule_support.dart';

/// A file that obeys a [FileUpload] rule. The handler gets it.
///
/// The [filename] is for display only. Do not use it as a path to store the file. The client controls it.
final class UploadedFile {
  /// Makes a file with its [bytes] and its [sniffedType].
  ///
  /// The constructor cleans the [filename] with [cleanFilename].
  UploadedFile(List<int> bytes, {required this.sniffedType, this.declaredType, String? filename})
    : bytes = Uint8List.fromList(bytes).asUnmodifiableView(),
      filename = cleanFilename(filename);

  /// The bytes of the file. You cannot change them.
  final Uint8List bytes;

  /// The media type that the first bytes of the file show, for example `image/png`.
  final String sniffedType;

  /// The media type that the client declared, or `null`. Do not trust it.
  final String? declaredType;

  /// The clean name of the file, or `null` if the client did not send a usable name.
  final String? filename;

  /// The number of bytes.
  int get length => bytes.length;

  /// Gives the bytes as a stream. You can call it more than one time.
  Stream<List<int>> openRead() => .value(bytes);

  /// The largest length of a clean filename, in UTF-8 bytes.
  static const maxFilenameBytes = 255;

  /// Gives a [name] that is safe to show.
  ///
  /// The function does these steps:
  ///
  /// 1. It removes the directories. Only the text after the last `/` or `\` stays.
  /// 2. It removes the control characters and the characters that change the direction of the text.
  /// 3. It removes the white space at the start and at the end.
  /// 4. It cuts the name to [maxFilenameBytes] UTF-8 bytes. It does not cut a character.
  ///
  /// If the result is empty, `.` or `..`, the function gives `null`.
  static String? cleanFilename(String? name) {
    if (name == null) return null;
    final last = name.lastIndexOf(RegExp(r'[/\\]'));
    final base = String.fromCharCodes(name.substring(last + 1).runes.where((rune) => !_hidden(rune))).trim();
    final kept = StringBuffer();
    var size = 0;
    for (final rune in base.runes) {
      size += utf8.encode(String.fromCharCode(rune)).length;
      if (size > maxFilenameBytes) break;
      kept.writeCharCode(rune);
    }
    final clean = kept.toString().trimRight();
    return clean.isEmpty || clean == '.' || clean == '..' ? null : clean;
  }

  /// Whether [rune] is a control character, a line separator or a character that changes the direction of the text.
  static bool _hidden(int rune) =>
      rune < 0x20 ||
      (rune >= 0x7f && rune <= 0x9f) ||
      rune == 0x061c ||
      (rune >= 0x200e && rune <= 0x200f) ||
      (rune >= 0x2028 && rune <= 0x2029) ||
      (rune >= 0x202a && rune <= 0x202e) ||
      (rune >= 0x2066 && rune <= 0x2069);

  /// Two files are equal when they have the same types, name and bytes.
  @override
  bool operator ==(Object other) =>
      other is UploadedFile &&
      other.sniffedType == sniffedType &&
      other.declaredType == declaredType &&
      other.filename == filename &&
      DataBytes(other.bytes) == DataBytes(bytes);

  @override
  int get hashCode => Object.hash(sniffedType, declaredType, filename, Object.hashAll(bytes));

  /// The name, the sniffed type and the length, for example `UploadedFile("a.png", image/png, 3 bytes)`.
  @override
  String toString() => 'UploadedFile(${filename == null ? 'no name' : '"$filename"'}, $sniffedType, $length bytes)';
}

/// The limits of the size of an image, in pixels.
final class ImageRule {
  /// Makes the limits. A `null` limit has no effect.
  const ImageRule({this.maxWidth, this.maxHeight});

  /// The largest width, or `null` for no maximum.
  final int? maxWidth;

  /// The largest height, or `null` for no maximum.
  final int? maxHeight;
}

/// A rule for a file part of a multipart request. The result is an [UploadedFile].
///
/// The rule finds the media type of the file from its first bytes, with [sniffMediaType]. Then it does these checks
/// and collects all the issues:
///
/// | Check | Issue |
/// |---|---|
/// | The file is empty | `TooSmall` (bytes). The rule does no other check |
/// | The file is larger than [maxBytes] | `413` `PayloadTooLarge` |
/// | The sniffed type is not in [types] | `FileTypeNotAllowed` |
/// | The declared type does not agree with the sniffed type | `FileTypeMismatch` |
/// | The [image] rule cannot read the size of the image | `InvalidImage` |
/// | The image is larger than the [image] rule | `TooLarge` (pixels) |
///
/// If [types] is empty, the rule accepts no file.
///
/// The [image] rule reads the size from the header of a PNG, JPEG, GIF, WebP or BMP file. It does not decode the
/// pixels. Thus, a file with a correct header and damaged pixels can pass.
///
/// The rule needs the bytes in memory. A `DataFile` with a stream gives `TypeMismatch`.
final class FileUpload extends Schema<UploadedFile> {
  /// Makes the rule.
  const FileUpload({required this.maxBytes, required this.types, this.image, this.description});

  /// The largest file, in bytes.
  final int maxBytes;

  /// The media types that the rule accepts, for example `{'image/png', 'image/jpeg'}`.
  final Set<String> types;

  /// The limits of an image, or `null` if the file does not have to be an image.
  final ImageRule? image;

  /// A description for people, or `null`.
  final String? description;

  @override
  Checked<UploadedFile> check(ParseContext context, Object? data) {
    if (data is! DataFile || data.bytes == null) return mismatch(.bytes, data);
    final bytes = data.bytes!;
    if (bytes.isEmpty) return Fail(Issues.single(const TooSmall(Bound(measure: .bytes, limit: 1))));

    final content = sniffMediaType(bytes);
    final declared = _declaredOf(content, data.declaredType);
    final sniffed = _refine(content, declared);
    final issues = [
      if (bytes.length > maxBytes) Issue(PayloadTooLarge(maxBytes)),
      ..._typeIssues(declared, sniffed),
      if (image case final rule?) ..._checkImage(rule, bytes),
    ];
    return passOrFail(
      issues,
      () => UploadedFile(bytes, sniffedType: sniffed, declaredType: data.declaredType, filename: data.filename),
    );
  }

  /// Gives the declared type of the file, with the [content] type that the bytes give.
  ///
  /// Excel on Windows declares a CSV file as `application/vnd.ms-excel`. If the content is text, read it as CSV.
  static String? _declaredOf(String content, String? declaredType) => switch (_essence(declaredType)) {
    final type? when content == 'text/plain' => _textAliases[type] ?? type,
    final type => type,
  };

  /// Gives the issues of the [sniffed] type: a type that [types] does not allow, or a type that is not the [declared]
  /// type.
  List<Issue> _typeIssues(String? declared, String sniffed) {
    final allowed = {for (final type in types) ?_essence(type)};
    return [
      if (!allowed.contains(sniffed)) Issue(FileTypeNotAllowed(sniffed, allowed.toList()..sort())),
      if (declared != null && declared != _unknown && sniffed != _unknown && declared != sniffed)
        Issue(FileTypeMismatch(declared: declared, sniffed: sniffed)),
    ];
  }

  /// Gives the issues of the image in [bytes] against the [rule]: an image that is not valid, or a side that is too large.
  static List<Issue> _checkImage(ImageRule rule, Uint8List bytes) {
    final size = imageSize(bytes);
    if (size == null) return [Issue(const InvalidImage())];
    final (width, height) = size;
    return [
      for (final (value, limit) in [(width, rule.maxWidth), (height, rule.maxHeight)])
        if (limit != null && value > limit)
          Issue(
            TooLarge(Bound(measure: .pixels, limit: limit)),
            received: Recorded(value),
          ),
    ];
  }

  @override
  SchemaDescription describe() => .new(
    'file',
    constraints: withoutNulls({
      'maxBytes': maxBytes,
      'types': [for (final type in types) ?_essence(type)]..sort(),
      'maxWidth': image?.maxWidth,
      'maxHeight': image?.maxHeight,
    }),
    description: description,
  );
}

/// The media type of a file with content that the sniffer does not know.
const _unknown = 'application/octet-stream';

/// The other names of a media type that browsers and systems declare, for example Windows for a ZIP file.
const _aliases = {
  'image/jpg': 'image/jpeg',
  'application/x-zip-compressed': 'application/zip',
  'application/x-zip': 'application/zip',
  'application/x-gzip': 'application/gzip',
  'audio/x-wav': 'audio/wav',
  'audio/wave': 'audio/wav',
  'audio/x-m4a': 'audio/mp4',
  'audio/m4a': 'audio/mp4',
  'audio/mp3': 'audio/mpeg',
  'audio/x-mp3': 'audio/mpeg',
};

/// The vendor names of a text type. They apply only if the content is text.
const _textAliases = {'application/vnd.ms-excel': 'text/csv'};

/// Gives the type and the subtype of a media type in lower case, without parameters. An alias, for example
/// `image/jpg` or `application/x-zip-compressed`, becomes its usual name.
String? _essence(String? type) {
  if (type == null) return null;
  final essence = type.split(';').first.trim().toLowerCase();
  if (essence.isEmpty) return null;
  return _aliases[essence] ?? essence;
}

/// Gives the [declared] type if it is a more exact name for the [sniffed] content. Otherwise gives [sniffed].
///
/// The first bytes cannot show the difference between all text types, or between all ZIP containers. Thus a text
/// file can be `text/csv` or `application/json`, and a ZIP file can be a `.docx` file.
String _refine(String sniffed, String? declared) {
  if (declared == null) return sniffed;
  final text =
      declared.startsWith('text/') ||
      declared == 'application/json' ||
      declared == 'application/xml' ||
      declared.endsWith('+json');
  final zip =
      declared.endsWith('+zip') ||
      declared.startsWith('application/vnd.openxmlformats-officedocument.') ||
      declared.startsWith('application/vnd.oasis.opendocument.');
  if ((sniffed == 'text/plain' && text) || (sniffed == 'application/zip' && zip)) return declared;
  return sniffed;
}

/// Gives the media type that the first bytes of [bytes] show.
///
/// | First bytes | Type |
/// |---|---|
/// | `89 50 4E 47 0D 0A 1A 0A` | `image/png` |
/// | `FF D8 FF` | `image/jpeg` |
/// | `GIF87a` or `GIF89a` | `image/gif` |
/// | `RIFF` and `WEBP` | `image/webp` |
/// | `RIFF` and `WAVE` | `audio/wav` |
/// | `BM` | `image/bmp` |
/// | `II*` or `MM` and `*` | `image/tiff` |
/// | `ftyp` box | `image/avif`, `image/heic`, `video/quicktime`, `audio/mp4` or `video/mp4` |
/// | `1A 45 DF A3` | `video/webm` |
/// | `OggS` | `audio/ogg` |
/// | `ID3`, or an MPEG audio frame sync `FF Ex` or `FF Fx` | `audio/mpeg` |
/// | `%PDF-` | `application/pdf` |
/// | `PK 03 04` | `application/zip` |
/// | `1F 8B` | `application/gzip` |
/// | UTF-8 text without control characters | `text/plain` |
///
/// For other bytes, the function gives `application/octet-stream`. It does not identify SVG, HTML or scripts as
/// such: they are text.
String sniffMediaType(List<int> bytes) {
  for (final (type, parts) in _signatures) {
    if (parts.every((part) => _hasAt(part, bytes))) return type;
  }
  if (_isFrameSync(bytes)) return 'audio/mpeg';
  if (_hasAt((4, ascii.encode('ftyp')), bytes) && bytes.length >= 12) {
    // A brand byte can be above `0x7F`. Do not throw for it: an unknown brand gives the default type.
    return _brand(ascii.decode(bytes.sublist(8, 12), allowInvalid: true));
  }
  if (_hasAt((0, ascii.encode('BM')), bytes) && bytes.length >= 26) return 'image/bmp';
  return _isText(bytes) ? 'text/plain' : _unknown;
}

/// The signatures that [sniffMediaType] reads first, in sequence.
///
/// Each signature has a media type and parts. A part is an offset and the bytes at that offset. The file has the
/// type if it has each part.
final _signatures = <(String, List<(int, List<int>)>)>[
  (
    'image/png',
    [
      (0, const [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    ],
  ),
  (
    'image/jpeg',
    [
      (0, const [0xff, 0xd8, 0xff]),
    ],
  ),
  ('image/gif', [(0, ascii.encode('GIF87a'))]),
  ('image/gif', [(0, ascii.encode('GIF89a'))]),
  ('image/webp', [(0, ascii.encode('RIFF')), (8, ascii.encode('WEBP'))]),
  ('audio/wav', [(0, ascii.encode('RIFF')), (8, ascii.encode('WAVE'))]),
  ('application/pdf', [(0, ascii.encode('%PDF-'))]),
  (
    'application/zip',
    [
      (0, const [0x50, 0x4b, 0x03, 0x04]),
    ],
  ),
  (
    'application/gzip',
    [
      (0, const [0x1f, 0x8b]),
    ],
  ),
  (
    'image/tiff',
    [
      (0, const [0x49, 0x49, 0x2a, 0x00]),
    ],
  ),
  (
    'image/tiff',
    [
      (0, const [0x4d, 0x4d, 0x00, 0x2a]),
    ],
  ),
  (
    'video/webm',
    [
      (0, const [0x1a, 0x45, 0xdf, 0xa3]),
    ],
  ),
  ('audio/ogg', [(0, ascii.encode('OggS'))]),
  ('audio/mpeg', [(0, ascii.encode('ID3'))]),
];

/// Whether the [bytes] have the bytes of the [part] at its offset.
bool _hasAt((int, List<int>) part, List<int> bytes) {
  final (offset, signature) = part;
  if (bytes.length < offset + signature.length) return false;
  for (var i = 0; i < signature.length; i++) {
    // The check above keeps the index in the range of the list.
    // ignore: avoid-unsafe-collection-methods
    if (bytes[offset + i] != signature[i]) return false;
  }
  return true;
}

/// Whether [bytes] start with the frame sync of MPEG audio, for example an MP3 file with no ID3 tag.
///
/// The 11 bits of the sync are set. The version is not the reserved `01`, and the layer is not `00`. Thus the
/// function does not take an AAC stream (layer `00`) for MP3.
bool _isFrameSync(List<int> bytes) {
  if (bytes.length < 2) return false;
  final [first, second, ...] = bytes;
  return first == 0xff && second & 0xe0 == 0xe0 && second & 0x18 != 0x08 && second & 0x06 != 0;
}

/// Gives the media type of an ISO base media file from its major [brand].
String _brand(String brand) => switch (brand) {
  'avif' || 'avis' => 'image/avif',
  'heic' || 'heix' || 'hevc' || 'heim' || 'heis' => 'image/heic',
  'qt  ' => 'video/quicktime',
  'M4A ' => 'audio/mp4',
  _ => 'video/mp4',
};

/// Whether the first 4 KiB of [bytes] are UTF-8 text without control characters. Tab, line feed, form feed and
/// carriage return are text.
bool _isText(List<int> bytes) {
  const sample = 4096;
  for (final byte in bytes.take(sample)) {
    if (byte == 0x7f || (byte < 0x20 && byte != 0x09 && byte != 0x0a && byte != 0x0c && byte != 0x0d)) return false;
  }
  final head = bytes.take(sample).toList();
  // The sample can cut the last character. Thus, also try the sample without its last three bytes.
  for (var cut = 0; cut <= 3 && cut < head.length; cut++) {
    try {
      utf8.decode(head.sublist(0, head.length - cut));
      return true;
    } on FormatException {
      if (bytes.length <= sample) return false;
    }
  }
  return false;
}

/// Gives the width and the height of a PNG, JPEG, GIF, WebP or BMP image from its header, or `null`.
///
/// The function does not decode the pixels. A width or a height of 0 gives `null`. This function does not throw.
(int, int)? imageSize(List<int> bytes) {
  final size = switch (sniffMediaType(bytes)) {
    'image/png' => _png(bytes),
    'image/jpeg' => _jpeg(bytes),
    'image/gif' => bytes.length < 10 ? null : (_le16(bytes, 6), _le16(bytes, 8)),
    'image/webp' => _webp(bytes),
    'image/bmp' => (_le32(bytes, 18).toSigned(32).abs(), _le32(bytes, 22).toSigned(32).abs()),
    _ => null,
  };
  if (size == null || size.$1 <= 0 || size.$2 <= 0) return null;
  return size;
}

int _le16(List<int> bytes, int at) => bytes[at] | bytes[at + 1] << 8;
int _le24(List<int> bytes, int at) => bytes[at] | bytes[at + 1] << 8 | bytes[at + 2] << 16;
int _le32(List<int> bytes, int at) => _le24(bytes, at) | bytes[at + 3] << 24;
int _be16(List<int> bytes, int at) => bytes[at] << 8 | bytes[at + 1];
int _be32(List<int> bytes, int at) => _be16(bytes, at) << 16 | _be16(bytes, at + 2);

/// Reads the `IHDR` chunk. It must be the first chunk.
(int, int)? _png(List<int> bytes) {
  if (bytes.length < 24 || ascii.decode(bytes.sublist(12, 16), allowInvalid: true) != 'IHDR') return null;
  return (_be32(bytes, 16), _be32(bytes, 20));
}

/// Reads the markers until the first start of frame (`SOF`).
(int, int)? _jpeg(List<int> bytes) {
  var at = 2;
  while (at + 3 < bytes.length) {
    final (:next, :size) = _jpegMarker(at, bytes);
    if (next == null) return size;
    at = next;
  }
  return null;
}

/// The result of a JPEG marker that stops the read with no size.
const _jpegEnd = (next: null, size: null);

/// Reads the marker at [at] of the JPEG bytes [bytes].
///
/// Gives the index of the next marker. At a start of frame, gives no index and the size of the image. If the bytes
/// are not correct, gives no index and no size.
({int? next, (int, int)? size}) _jpegMarker(int at, List<int> bytes) {
  // The loop of `_jpeg` keeps the index in the range of the list.
  // ignore: avoid-unsafe-collection-methods
  if (bytes[at] != 0xff) return _jpegEnd;
  // ignore: avoid-unsafe-collection-methods
  final marker = bytes[at + 1];
  if (marker == 0xff) return (next: at + 1, size: null);
  if (marker == 0x01 || (marker >= 0xd0 && marker <= 0xd8)) return (next: at + 2, size: null);
  if (marker == 0xd9 || marker == 0xda) return _jpegEnd;
  final length = _be16(bytes, at + 2);
  if (length < 2) return _jpegEnd;
  if (!_isStartOfFrame(marker)) return (next: at + 2 + length, size: null);
  return (next: null, size: at + 9 > bytes.length ? null : (_be16(bytes, at + 7), _be16(bytes, at + 5)));
}

/// Whether the JPEG [marker] is a start of frame (`SOF`). `C4`, `C8` and `CC` are other markers.
bool _isStartOfFrame(int marker) =>
    marker >= 0xc0 && marker <= 0xcf && marker != 0xc4 && marker != 0xc8 && marker != 0xcc;

/// Reads the first chunk: `VP8 ` (lossy), `VP8L` (lossless) or `VP8X` (extended).
(int, int)? _webp(List<int> bytes) {
  if (bytes.length < 30) return null;
  switch (ascii.decode(bytes.sublist(12, 16), allowInvalid: true)) {
    case 'VP8 ':
      // The check above keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      if (bytes[23] != 0x9d || bytes[24] != 0x01 || bytes[25] != 0x2a) return null;
      return (_le16(bytes, 26) & 0x3fff, _le16(bytes, 28) & 0x3fff);
    case 'VP8L':
      // The check above keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      if (bytes[20] != 0x2f) return null;
      final bits = _le32(bytes, 21);
      return ((bits & 0x3fff) + 1, ((bits >> 14) & 0x3fff) + 1);
    case 'VP8X':
      return (_le24(bytes, 24) + 1, _le24(bytes, 27) + 1);
    default:
      return null;
  }
}
