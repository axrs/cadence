/// The codec for HTML form bodies. It decodes only.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cadence_contract/cadence_contract.dart';

import '../http/encoded_body.dart';
import '../http/media_type.dart';
import 'codec.dart';

/// The codec for `application/x-www-form-urlencoded` request bodies. It decodes only.
///
/// The [decode] method gives a `Map<String, Object?>`. A name that occurs one time has a `String` value. A name that
/// occurs two times or more has a `List<String>` value, in the order of the body. A `+` is a space. A name with no
/// `=` has an empty value.
///
/// Each value is a text. To read a number or a flag, parse the Data with `Coercion.fromText`.
///
/// The [decode] method refuses a body with more than [maxNodes] fields, and a body with more than
/// [maxKeysPerObject] different names, with `TooLarge`. It counts the fields before it decodes them. The map of the
/// names uses `SeededHash`, because the client chooses the names.
final class FormCodec implements Codec {
  /// Makes the codec. The decoder reads a maximum of [maxNodes] fields, with a maximum of [maxKeysPerObject]
  /// different names, in one body.
  const FormCodec({this.maxNodes = defaultMaxNodes, this.maxKeysPerObject = defaultMaxKeysPerObject});

  /// The default of [maxNodes].
  static const defaultMaxNodes = Codec.defaultMaxNodes;

  /// The default of [maxKeysPerObject].
  static const defaultMaxKeysPerObject = Codec.defaultMaxKeysPerObject;

  /// The maximum number of fields in one body. Each `name=value` counts as one field, also a name that occurs again.
  ///
  /// A body of 1 MiB such as `a&a&a…` has about 500,000 fields. Above the limit, [decode] gives `TooLarge`.
  final int maxNodes;

  /// The maximum number of different names in one body. Above the limit, [decode] gives `TooLarge`.
  ///
  /// If you make `RequestLimits.keysPerObject` larger, make this limit larger too.
  final int maxKeysPerObject;

  @override
  MediaType get mediaType => .form;

  @override
  Set<MediaType> get accepts => _accepts;

  static final _accepts = Set.unmodifiable({MediaType.form});

  /// The media type of a problem response. This codec does not encode, so a problem uses JSON.
  @override
  MediaType get problemType => .problemJson;

  @override
  bool get canDecode => true;

  /// Always `false`. This codec decodes only.
  @override
  bool get canEncode => false;

  /// Always `true`. Each value of a form is a text.
  @override
  bool get textOnly => true;

  @override
  Checked<Object?> decode(Uint8List bytes, {String? charset, Map<String, String> parameters = const {}}) {
    if (charset != null && !const {'utf-8', 'utf8', 'us-ascii'}.contains(charset.toLowerCase())) {
      return Fail(Issues.single(const Malformed('form')));
    }
    if (_fieldCount(bytes) > maxNodes) return Fail(Issues.single(TooLarge(Bound(measure: .items, limit: maxNodes))));
    try {
      return _fields(utf8.decode(bytes));
    } on FormatException catch (error) {
      return Fail(Issues.single(Malformed('form', error.offset)));
    }
  }

  /// Counts the fields in [bytes]: each part between two `&` that is not empty. Stops after [maxNodes] + 1 fields.
  int _fieldCount(Uint8List bytes) {
    var count = 0;
    for (var i = 0; i < bytes.length && count <= maxNodes; i++) {
      // The loop and the check keep the indexes in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      if (bytes[i] != 0x26 && (i == 0 || bytes[i - 1] == 0x26)) count++;
    }
    return count;
  }

  /// Gives the fields of the decoded [text], or the issue of the first bad field or of too many names.
  Checked<Object?> _fields(String text) {
    final fields = SeededHash.textMap<Object?>();
    var offset = 0;
    for (final part in text.split('&')) {
      // The next line changes the offset, so the start must come first.
      // ignore: move-variable-closer-to-its-usage
      final start = offset;
      offset += part.length + 1;
      if (part.isEmpty) continue;
      final field = _field(part);
      if (field == null) return Fail(Issues.single(Malformed('form', start)));
      _add(fields, field);
      if (fields.length > maxKeysPerObject) {
        return Fail(Issues.single(TooLarge(Bound(measure: .items, limit: maxKeysPerObject))));
      }
    }
    return Pass(fields);
  }

  /// Gives the decoded name and value of the [part], or `null` for a bad percent escape or bytes that are not UTF-8.
  static (String, String)? _field(String part) {
    final i = part.indexOf('=');
    try {
      return (
        Uri.decodeQueryComponent(i < 0 ? part : part.substring(0, i)),
        i < 0 ? '' : Uri.decodeQueryComponent(part.substring(i + 1)),
      );
    } on Object {
      return null;
    }
  }

  /// Adds the [field] to the [fields]. A name that occurs again gives a list of its values.
  static void _add(Map<String, Object?> fields, (String, String) field) {
    final (name, value) = field;
    fields.update(
      name,
      (old) => switch (old) {
        final String first => <String>[first, value],
        final List<String> values => values..add(value),
        _ => value,
      },
      ifAbsent: () => value,
    );
  }

  /// Always returns a `Fail` with an internal issue. This codec decodes only.
  @override
  Checked<EncodedBody> encode(Object? data) =>
      Fail(Issues.single(Unexpected(UnsupportedError('FormCodec decodes only. It cannot encode a response.'))));
}
