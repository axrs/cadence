/// The namespace of an app for the commands that do not build the app.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'cadence_config.dart';

/// The path of the file in which a build of the app records its namespace, relative to the service.
///
/// `cadence check`, `cadence openapi` and `cadence dev` build the app, and write the namespace of the app to this
/// file. `cadence trace`, `cadence explain` and `cadence explorer --env` do not build the app, so they read it.
const namespaceRecordPath = '.dart_tool/cadence/namespace';

/// Writes [namespace] to the file of [namespaceRecordPath] in [service].
///
/// If the file does not open, this function does nothing. The record is only a help. This function does not throw.
Future<void> recordNamespace(Directory service, String namespace) async {
  try {
    final file = File('${service.path}/$namespaceRecordPath');
    await file.parent.create(recursive: true);
    await file.writeAsString(namespace);
  } on Object catch (_) {
    // The record is only a help. A command that needs the namespace uses `cadence` if there is no record.
  }
}

/// Gives the namespace of the app in [service], for a command that does not build the app.
///
/// The order of the sources:
///
/// 1. The key `namespace` of [config], if the file gives it.
/// 2. The namespace that the last build of the app recorded (see [namespaceRecordPath]).
/// 3. `cadence`.
///
/// This function does not throw.
Future<String> namespaceOf(CadenceConfig? config, Directory service) async {
  if (config?.namespace case final namespace?) return namespace;
  try {
    final file = File('${service.path}/$namespaceRecordPath');
    if (await file.exists()) {
      final recorded = (await file.readAsString()).trim();
      if (Problem.namespacePattern.hasMatch(recorded)) return recorded;
    }
  } on Object catch (_) {
    // A record that does not open gives the default.
  }
  return Problem.defaultNamespace;
}
