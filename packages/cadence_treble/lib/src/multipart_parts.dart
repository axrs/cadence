/// The parts of a `multipart/form-data` request body, made from Data.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart' as cadence;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:treble/treble.dart' as treble;

/// Gives a treble `MultipartBody` that `MultipartCodec` decodes into the same Data as [data].
///
/// The [data] must be a map. Each field becomes parts:
///
/// * A `DataFile` becomes a file part, with its filename and its type. A file with no filename gets the name of the
///   field as its filename, because `MultipartCodec` reads only a part with a filename as a file.
/// * A list of files becomes one file part for each file, all with the name of the field.
/// * A text, a number, a boolean, a timestamp, a decimal or bytes becomes a text part. Its text is the JSON text.
/// * A `null` field becomes no part.
/// * Each other field, for example a map or a list, goes in one part with the name `json` and the type
///   `application/json`. `MultipartCodec` puts the fields of this part in the Data.
///
/// If the [data] is not a map, or a file is a stream, gives an `InvalidRequestFailure`. This function does not
/// throw.
treble.Result<treble.MultipartBody> multipartOf(Object? data) {
  if (data is! Map<String, Object?>) {
    return const treble.Err(treble.InvalidRequestFailure('A multipart body must be a map of fields.'));
  }
  if (data.values.any(_hasStream)) {
    return const treble.Err(treble.InvalidRequestFailure('A multipart body from the client cannot send a stream.'));
  }
  final parts = <treble.Part>[];
  final json = <String, Object?>{};
  for (final MapEntry(key: name, :value) in data.entries) {
    if (_partsOf(name, value) case final found?) {
      parts.addAll(found);
    } else {
      json[name] = value;
    }
  }
  return _withJson(parts, json);
}

/// Whether the [value] is a file with a stream, or a list that holds one.
bool _hasStream(Object? value) => switch (value) {
  DataFile(bytes: null) => true,
  List<Object?>() => value.any(_hasStream),
  _ => false,
};

/// Gives the parts of the field [name] with the [value], or `null` if the value goes in the JSON part.
List<treble.Part>? _partsOf(String name, Object? value) => switch (value) {
  null => const [],
  DataFile() => [_filePart(name, value)],
  List<Object?>(isNotEmpty: true) when value.every((item) => item is DataFile) => [
    for (final file in value.cast<DataFile>()) _filePart(name, file),
  ],
  String() || num() || bool() || DataTimestamp() || DataDecimal() || DataBytes() => [
    treble.FieldPart(name, _text(value)),
  ],
  _ => null,
};

/// Gives the file part of the field [name] with the [file], which has bytes.
treble.Part _filePart(String name, DataFile file) => treble.FilePart(
  name,
  file.bytes!,
  filename: file.filename ?? name,
  contentType: file.declaredType ?? 'application/octet-stream',
);

/// Gives the JSON text of a single [value], with no quotes around a text.
String _text(Object value) => switch (const cadence.JsonCodec().encode(value)) {
  Pass(value: cadence.EncodedBody(:final bytes?)) => switch (jsonDecode(utf8.decode(bytes))) {
    final String text => text,
    final other => '$other',
  },
  _ => '$value',
};

/// Gives the body of the [parts], with a JSON part for the [json] fields if there are any.
treble.Result<treble.MultipartBody> _withJson(List<treble.Part> parts, Map<String, Object?> json) {
  if (json.isEmpty) return treble.Ok(treble.MultipartBody(parts));
  return switch (const cadence.JsonCodec().encode(json)) {
    Pass(value: cadence.EncodedBody(:final bytes?)) => treble.Ok(
      treble.MultipartBody([...parts, treble.FilePart('json', bytes, contentType: 'application/json')]),
    ),
    _ => const treble.Err(treble.InvalidRequestFailure('The JSON codec cannot encode the fields of the body.')),
  };
}
