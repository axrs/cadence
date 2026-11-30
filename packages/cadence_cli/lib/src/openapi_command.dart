/// The command `cadence openapi`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart' show openApiDocument;

import 'app_runner.dart';
import 'asyncapi.dart';
import 'cadence_config.dart';
import 'exit_codes.dart';
import 'runner_result.dart';

/// Runs `cadence openapi` for the [config] of the service in [directory], and gives the exit code.
///
/// The command builds the app with the tooling root, and makes the OpenAPI 3.1 document of each known version from
/// its contract snapshot (see `openApiDocument`). The title of a document is the package of the app. The bodies
/// are in the media types of the codecs of the app. The security of each operation comes from its route. The
/// [server] is the base URL of the API. The default is `/`.
///
/// If [asyncApi] is `true`, the command makes the AsyncAPI 3.0 document of the events of the app instead (see
/// `asyncApiDocument`). The events are the outbox routes and the analytics routes of its effects. The events have no
/// version, so there is one document. Its version is the [version], or the last known version of the app.
///
/// - If [version] is not `null`, the command makes the document of that version only.
/// - If [file] is `null`, writes the JSON to [out]. If there are two or more documents, the JSON is an object with
///   the document of each version, by the name of the version.
/// - If [file] is not `null`, writes each document to a file. If there are two or more documents, the name of each
///   file has `.v<version>` before its extension, for example `openapi.v2.json`.
///
/// The exit code is:
///
/// - [exitOk] if the command wrote the documents.
/// - [exitProblem] if the build has issues, the runner gives no result, the [version] is not known, or a file is
///   not written.
/// - [exitConfig] if a function of the configuration does not agree with its contract.
///
/// This method does not throw.
Future<int> openApi(
  CadenceConfig config, {
  required Directory directory,
  required AppRunner runner,
  required StringSink out,
  required StringSink err,
  String? version,
  String? file,
  String? server,
  bool asyncApi = false,
}) async {
  final (export, code) = await runExport(config, 'openapi', directory: directory, runner: runner, err: err);
  if (export == null) return code;
  if (asyncApi) return _write(_asyncApiOf(config, export, version), file: file, out: out, err: err);
  if (version != null && !export.versions.containsKey(version)) {
    err.writeln('The app has no version $version. The versions are: ${export.versions.keys.join(', ')}.');
    return exitProblem;
  }
  final documents = _openApiOf(config, export, (version: version, server: server));
  if (file == null) {
    out.writeln(_encoder.convert(documents.length == 1 ? documents.values.single : documents));
    return exitOk;
  }
  return _writeAll(documents, file: file, out: out, err: err);
}

/// The encoder of the documents.
const _encoder = JsonEncoder.withIndent('  ');

/// Gives the text of the AsyncAPI document of the events of the [export].
String _asyncApiOf(CadenceConfig config, Export export, String? version) => _encoder.convert(
  asyncApiDocument(
    export.events,
    title: config.app.package,
    version: version ?? export.versions.keys.lastOrNull ?? '1',
    namespace: export.namespace,
  ),
);

/// Gives the OpenAPI document of each version of the [export], or of the version that the [options] give.
Map<String, Object?> _openApiOf(CadenceConfig config, Export export, ({String? version, String? server}) options) => {
  for (final name in options.version == null ? export.versions.keys.toList() : [options.version!])
    name: openApiDocument(
      export.versions[name]!,
      title: config.app.package,
      version: name,
      mediaTypes: export.mediaTypes,
      routes: export.routes,
      servers: [options.server ?? '/'],
      namespace: export.namespace,
      versioning: export.versioning[name] ?? const {},
    ),
};

/// Writes each of the [documents] to the [file]. If there are two or more, each version gets a path of its own.
Future<int> _writeAll(
  Map<String, Object?> documents, {
  required String file,
  required StringSink out,
  required StringSink err,
}) async {
  for (final MapEntry(key: name, value: document) in documents.entries) {
    final path = documents.length == 1 ? file : versionedPath(file, name);
    try {
      await File(path).writeAsString('${_encoder.convert(document)}\n');
    } on Object catch (error) {
      err.writeln('cadence openapi did not write $path: $error');
      return exitProblem;
    }
    out.writeln('Wrote $path');
  }
  return exitOk;
}

/// Writes the [text] to [out], or to the [file] if it is not `null`, and gives the exit code.
Future<int> _write(String text, {required String? file, required StringSink out, required StringSink err}) async {
  if (file == null) {
    out.writeln(text);
    return exitOk;
  }
  try {
    await File(file).writeAsString('$text\n');
  } on Object catch (error) {
    err.writeln('cadence openapi did not write $file: $error');
    return exitProblem;
  }
  out.writeln('Wrote $file');
  return exitOk;
}

/// Gives [path] with `.v<version>` before its extension, for example `openapi.v2.json` for `openapi.json`.
String versionedPath(String path, String version) {
  final slash = path.lastIndexOf(RegExp(r'[/\\]'));
  final dot = path.lastIndexOf('.');
  return dot > slash + 1 ? '${path.substring(0, dot)}.v$version${path.substring(dot)}' : '$path.v$version';
}
