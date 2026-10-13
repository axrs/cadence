/// Writes `lib/src/templates/shelf_template.g.dart` from the files in `template/shelf`.
///
/// The name of each file of the template ends with `.tmpl`, so that the tools of this workspace do not read the
/// files as code or as packages. The script removes the `.tmpl`.
///
/// Run `dart run tool/bundle_templates.dart` in `packages/cadence_cli` after you change a file of the template. The
/// CLI cannot read the folder `template` after `dart pub global activate`, so it keeps the texts in code. The
/// script also puts the current version of each cadence package in place of `{{package}}`.
library;

import 'dart:io';

/// The path of the generated file, from the root of the package.
const bundlePath = 'lib/src/templates/shelf_template.g.dart';

void main() {
  File(bundlePath).writeAsStringSync(bundleTemplate(Directory('template/shelf'), Directory('..')));
  stdout.writeln('Wrote $bundlePath.');
}

/// Gives the text of the generated file for the template in [template].
///
/// The version of a package `{{name}}` comes from `name/pubspec.yaml` in [packages].
String bundleTemplate(Directory template, Directory packages) {
  final files = [
    for (final entity in template.listSync(recursive: true))
      if (entity is File) entity,
  ]..sort((a, b) => _relative(a, template).compareTo(_relative(b, template)));
  final out = StringBuffer()
    ..writeln('// GENERATED CODE. Do not change this file. Run tool/bundle_templates.dart to write it again.')
    ..writeln()
    ..writeln("import 'project_template.dart';")
    ..writeln()
    ..writeln('/// The template of a service on shelf, for `cadence create --runtime shelf`.')
    ..writeln("const shelfTemplate = ProjectTemplate('shelf', {");
  for (final file in files) {
    final text = file
        .readAsStringSync()
        .replaceAll('\r\n', '\n')
        .replaceAllMapped(
          RegExp(r'\{\{([a-z_]+)\}\}'),
          (match) => _versionOf(packages, match[1]!),
        );
    out
      ..writeln("  '${_relative(file, template)}': r'''")
      ..write(text)
      ..writeln("''',");
  }
  out.writeln('});');
  return out.toString();
}

String _relative(File file, Directory root) {
  final path = file.path.substring(root.path.length + 1).replaceAll(Platform.pathSeparator, '/');
  return path.endsWith('.tmpl') ? path.substring(0, path.length - '.tmpl'.length) : path;
}

String _versionOf(Directory packages, String package) {
  final pubspec = File('${packages.path}/$package/pubspec.yaml').readAsLinesSync();
  return pubspec.firstWhere((line) => line.startsWith('version: ')).substring('version: '.length).trim();
}
