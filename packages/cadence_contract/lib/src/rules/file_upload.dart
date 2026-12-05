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
import 'media_sniffing.dart';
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
