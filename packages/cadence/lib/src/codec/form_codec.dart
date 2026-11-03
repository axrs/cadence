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
final class FormCodec implements Codec {
  /// Makes the codec.
  const FormCodec();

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
    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException catch (error) {
      return Fail(Issues.single(Malformed('form', error.offset)));
    }
    final fields = <String, Object?>{};
    var offset = 0;
    for (final part in text.split('&')) {
      // The next line changes the offset, so the start must come first.
      // ignore: move-variable-closer-to-its-usage
      final start = offset;
      offset += part.length + 1;
      if (part.isEmpty) continue;
      final i = part.indexOf('=');
      final String name;
      final String value;
      try {
        name = Uri.decodeQueryComponent(i < 0 ? part : part.substring(0, i));
        value = i < 0 ? '' : Uri.decodeQueryComponent(part.substring(i + 1));
      } on Object {
        // A bad percent escape, or escaped bytes that are not UTF-8.
        return Fail(Issues.single(Malformed('form', start)));
      }
      fields[name] = switch (fields[name]) {
        final String first => <String>[first, value],
        final List<String> values => values..add(value),
        _ => value,
      };
    }
    return Pass(fields);
  }

  /// Always returns a `Fail` with an internal issue. This codec decodes only.
  @override
  Checked<EncodedBody> encode(Object? data) =>
      Fail(Issues.single(Unexpected(UnsupportedError('FormCodec decodes only. It cannot encode a response.'))));
}
