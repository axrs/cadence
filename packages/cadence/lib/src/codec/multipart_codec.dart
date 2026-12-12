/// The codec of `multipart/form-data` request bodies (RFC 7578).
library;

import 'dart:convert' hide JsonCodec;
import 'dart:typed_data';

import 'package:cadence_contract/cadence_contract.dart';

import '../http/encoded_body.dart';
import '../http/media_type.dart';
import 'codec.dart';
import 'json_codec.dart';

/// Decodes a `multipart/form-data` body into Data. It does not encode.
///
/// The Data is a map from the name of each part to its value:
///
/// - A part without a filename is a text, under `Coercion.fromText`.
/// - A part with a filename is a `DataFile`, with the filename and the declared type of the part.
/// - A part with an empty filename and no content is not in the map. A browser sends this part for a file input that
///   the user did not fill, so an optional file field is absent.
/// - If two parts have the same name, the value is a list.
/// - A part with the name `json` and the type `application/json` is decoded, and its fields go in the map.
///
/// The codec applies these limits. The engine applies the limit of the endpoint before the codec.
///
/// | Limit | Issue |
/// |---|---|
/// | [maxBytes] for the whole body | `413` `PayloadTooLarge` |
/// | [maxParts] | `422` `TooLarge` (items) |
/// | [maxHeaderBytes] for the headers of one part | `400` `Malformed` |
final class MultipartCodec implements Codec {
  /// Makes the codec with its limits.
  const MultipartCodec({this.maxBytes = 5 << 20, this.maxParts = 100, this.maxHeaderBytes = 8 << 10});

  /// The largest body, in bytes. The default is 5 MiB.
  final int maxBytes;

  /// The largest number of parts.
  final int maxParts;

  /// The largest size of the headers of one part, in bytes.
  final int maxHeaderBytes;

  @override
  MediaType get mediaType => .multipart;

  @override
  Set<MediaType> get accepts => _accepts;

  static final _accepts = Set.unmodifiable({MediaType.multipart});

  @override
  MediaType get problemType => .problemJson;

  @override
  bool get canDecode => true;

  @override
  bool get canEncode => false;

  @override
  bool get textOnly => true;

  static final _boundary = RegExp(r"^[0-9A-Za-z'()+_,\-./:=? ]{0,69}[0-9A-Za-z'()+_,\-./:=?]$");

  @override
  Checked<Object?> decode(Uint8List bytes, {String? charset, Map<String, String> parameters = const {}}) {
    if (bytes.length > maxBytes) return Fail(Issues.single(PayloadTooLarge(maxBytes)));
    final boundary = parameters['boundary'];
    if (boundary == null || !_boundary.hasMatch(boundary)) return _malformed(0);
    final delimiter = ascii.encode('--$boundary');
    final at = _indexOf(bytes, delimiter, 0);
    if (at < 0) return _malformed(0);
    return _readParts(bytes, at + delimiter.length, ascii.encode('\r\n--$boundary')).map(_fieldsOf);
  }

  /// Reads the parts of [bytes] from the offset [start], after the first boundary. Each part ends at [next].
  ///
  /// Gives the entries of the parts, in sequence. The last boundary ends with `--`.
  Checked<List<(String, Object?)>> _readParts(Uint8List bytes, int start, Uint8List next) {
    final entries = <(String, Object?)>[];
    var (at, parts) = (start, 0);
    while (!_startsWith(bytes, at, const [0x2d, 0x2d])) {
      final lineEnd = _skipBlanks(bytes, at);
      if (!_startsWith(bytes, lineEnd, _crlf)) return _malformed<List<(String, Object?)>>(lineEnd);
      if (++parts > maxParts) return Fail(Issues.single(TooLarge(Bound(measure: .items, limit: maxParts))));
      switch (_part(bytes, lineEnd + 2, next)) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(value: (final found, final end)):
          entries.addAll(found);
          at = end;
      }
    }
    return Pass(entries);
  }

  /// Reads the part with its headers at [at]. Gives the entries of the part, and the offset after its boundary.
  ///
  /// A file field with no file and no content gives no entry.
  Checked<(List<(String, Object?)>, int)> _part(Uint8List bytes, int at, Uint8List next) {
    final headerEnd = _startsWith(bytes, at, _crlf) ? at : _indexOf(bytes, _blankLine, at);
    if (headerEnd < 0 || headerEnd - at > maxHeaderBytes) return _malformed(at);
    final contentStart = headerEnd == at ? at + 2 : headerEnd + 4;
    final contentEnd = _indexOf(bytes, next, contentStart);
    if (contentEnd < 0) return _malformed(contentStart);
    final headers = _headers(_headerText(bytes.sublist(at, headerEnd)));
    final disposition = _disposition(headers['content-disposition']);
    if (disposition == null) return _malformed(at);
    final content = Uint8List.sublistView(bytes, contentStart, contentEnd);
    final end = contentEnd + next.length;
    if (disposition case (_, '') when content.isEmpty) return Pass((const [], end));
    return _value(
      disposition,
      headers['content-type'],
      content,
    ).map((value) => (_entriesOf(disposition.$1, value), end));
  }

  /// Gives the entries of a part with the [name]. The fields of a `json` part with an object are entries of their own.
  static List<(String, Object?)> _entriesOf(String name, Object? value) =>
      name == 'json' && value is Map<String, Object?>
      ? [for (final MapEntry(:key, :value) in value.entries) (key, value)]
      : [(name, value)];

  /// Gives the offset after the spaces and the tabs at [at].
  static int _skipBlanks(Uint8List bytes, int at) {
    var end = at;
    // The check of the length keeps the index in the range of the list.
    // ignore: avoid-unsafe-collection-methods
    while (end < bytes.length && (bytes[end] == 0x20 || bytes[end] == 0x09)) {
      end++;
    }
    return end;
  }

  /// Gives the value of one part: a `DataFile`, a decoded JSON object, or a text.
  static Checked<Object?> _value((String, String?) disposition, String? type, Uint8List content) {
    final (name, filename) = disposition;
    final declared = type == null ? null : MediaType.tryParse(type);
    if (filename != null) return Pass(_file(filename, declared, content));
    if (name == 'json' && declared != null && declared.type == 'application' && declared.subtype == 'json') {
      // The JSON codec refuses arrays and objects deeper than `JsonCodec.maxDepth`, as for a body of JSON.
      return switch (const JsonCodec().decode(Uint8List.fromList(content))) {
        Pass(:final value) => Pass(value),
        Fail() => Fail(Issues.single(const Malformed('json'))),
      };
    }
    try {
      return Pass(utf8.decode(content));
    } on FormatException {
      return Fail(Issues.single(Malformed(name == 'json' ? 'json' : 'multipart')));
    }
  }

  /// Gives the file of a part with the [filename]. A part with no media type is `application/octet-stream`.
  static DataFile _file(String filename, MediaType? declared, Uint8List content) => DataFile.bytes(
    Uint8List.fromList(content),
    filename: filename,
    declaredType: declared == null ? 'application/octet-stream' : '${declared.type}/${declared.subtype}',
  );

  /// Gives the fields of the [entries], in the order of the first entry of each name. A name with two values or more
  /// has a list of its values.
  static Map<String, Object?> _fieldsOf(List<(String, Object?)> entries) {
    final grouped = <String, List<Object?>>{};
    for (final (name, value) in entries) {
      (grouped[name] ??= []).add(value);
    }
    return {
      for (final MapEntry(:key, :value) in grouped.entries)
        key: switch (value) {
          [final one] => one,
          final many => many,
        },
    };
  }

  /// Gives the text of the header block of a part.
  ///
  /// A browser sends a field name and a file name as UTF-8 (RFC 7578 §5.1). If the bytes are not UTF-8, they are
  /// Latin-1.
  static String _headerText(List<int> bytes) {
    try {
      return utf8.decode(bytes);
    } on FormatException {
      return latin1.decode(bytes);
    }
  }

  /// Reads the headers of a part. The names are in lower case.
  static Map<String, String> _headers(String block) => {
    for (final line in block.split('\r\n'))
      if (line.indexOf(':') case final colon when colon > 0)
        line.substring(0, colon).trim().toLowerCase(): line.substring(colon + 1).trim(),
  };

  /// Reads `form-data; name="…"; filename="…"`. Gives the name and the filename, or `null` if the header is not
  /// correct.
  static (String, String?)? _disposition(String? header) {
    if (header == null) return null;
    final match = _formData.firstMatch(header);
    if (match == null) return null;
    final parameters = {
      for (final parameter in _parameter.allMatches(header.substring(match.end)))
        parameter.group(1)!.toLowerCase(): _valueOf(parameter),
    };
    final name = parameters['name'];
    if (name == null || name.isEmpty) return null;
    return (name, parameters['filename']);
  }

  /// Gives the value of a [parameter] of the disposition, with no quotes.
  ///
  /// A browser writes a quote, CR and LF as `%22`, `%0D` and `%0A`, and a backslash as it is (WHATWG). Thus a
  /// backslash is not an escape, and a file name such as `C:\dir\a.txt` keeps it.
  static String _valueOf(RegExpMatch parameter) => switch (parameter.group(2)) {
    null => parameter.group(3)!,
    final quoted => quoted.replaceAllMapped(
      _percent,
      (escaped) => String.fromCharCode(int.parse(escaped.group(1)!, radix: 16)),
    ),
  };

  static final _formData = RegExp(r'^\s*form-data\s*', caseSensitive: false);
  static final _parameter = RegExp(r';\s*([A-Za-z0-9!#$%&*+.^_`|~-]+)\s*=\s*(?:"([^"]*)"|([^;\s]*))');
  static final _percent = RegExp('%(22|0[Dd]|0[Aa])');
  static const _crlf = [0x0d, 0x0a];
  static const _blankLine = [0x0d, 0x0a, 0x0d, 0x0a];

  static Fail<T> _malformed<T>(int offset) => .new(Issues.single(Malformed('multipart', offset: offset)));

  static bool _startsWith(Uint8List bytes, int at, List<int> prefix) {
    if (at + prefix.length > bytes.length) return false;
    for (var i = 0; i < prefix.length; i++) {
      // The check above keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      if (bytes[at + i] != prefix[i]) return false;
    }
    return true;
  }

  static int _indexOf(Uint8List bytes, List<int> pattern, int from) {
    final first = pattern.first;
    for (var i = from; i <= bytes.length - pattern.length; i++) {
      // The loop keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      if (bytes[i] == first && _startsWith(bytes, i, pattern)) return i;
    }
    return -1;
  }

  @override
  Checked<EncodedBody> encode(Object? data) =>
      Fail(Issues.single(Unexpected(UnsupportedError('MultipartCodec decodes only. It cannot encode a response.'))));
}
