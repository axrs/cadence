/// Finds the media type of a file from its first bytes, and the size of an image.
library;

import 'dart:convert';

/// The media type of a file of an unknown type.
const _unknown = 'application/octet-stream';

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
