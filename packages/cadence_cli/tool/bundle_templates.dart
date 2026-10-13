/// Writes `lib/src/templates/shelf_template.g.dart` from the files in `template/shelf` and `template/shelf_postgres`.
///
/// The name of each file of the template ends with `.tmpl`, so that the tools of this workspace do not read the
/// files as code or as packages. The script removes the `.tmpl`.
///
/// Run `dart run tool/bundle_templates.dart` in `packages/cadence_cli` after you change a file of the template. The
/// CLI cannot read the folder `template` after `dart pub global activate`, so it keeps the texts in code. The
/// script also puts the current version of each cadence package in place of `{{package}}`.
///
/// The folder `template/shelf_postgres` has only the files that `cadence create --db postgres` adds or changes. The
/// Postgres template is the shelf template with these files.
library;

import 'dart:io';

/// The path of the generated file, from the root of the package.
const bundlePath = 'lib/src/templates/shelf_template.g.dart';

void main() {
  File(bundlePath).writeAsStringSync(bundleTemplate(Directory('template'), Directory('..')));
  stdout.writeln('Wrote $bundlePath.');
}

/// Gives the text of the generated file for the templates in the folder [templates].
///
/// The version of a package `{{name}}` comes from `name/pubspec.yaml` in [packages].
String bundleTemplate(Directory templates, Directory packages) {
  final shelf = _filesOf(Directory('${templates.path}/shelf'), packages);
  final postgres = {...shelf, ..._filesOf(Directory('${templates.path}/shelf_postgres'), packages)};
  final out = StringBuffer()
    ..writeln('// GENERATED CODE. Do not change this file. Run tool/bundle_templates.dart to write it again.')
    ..writeln()
    ..writeln("import 'project_template.dart';")
    ..writeln()
    ..writeln('/// The template of a service on shelf, for `cadence create --runtime shelf`.')
    ..writeln("const shelfTemplate = ProjectTemplate('shelf', {");
  _writeFiles(out, shelf);
  out
    ..writeln('});')
    ..writeln()
    ..writeln('/// The template of a service on shelf with Postgres, for `cadence create --db postgres`.')
    ..writeln("const shelfPostgresTemplate = ProjectTemplate('shelf', {");
  _writeFiles(out, postgres);
  out.writeln('});');
  return out.toString();
}

/// Gives the text of each file of the [template], by its path, with the versions of the [packages].
Map<String, String> _filesOf(Directory template, Directory packages) => {
  for (final entity in template.listSync(recursive: true))
    if (entity is File)
      _relative(entity, template): entity
          .readAsStringSync()
          .replaceAll('\r\n', '\n')
          .replaceAllMapped(RegExp(r'\{\{([a-z_]+)\}\}'), (match) => _versionOf(packages, match[1]!)),
};

/// Writes each file of [files] to [out], in the sequence of the paths.
void _writeFiles(StringBuffer out, Map<String, String> files) {
  for (final path in files.keys.toList()..sort()) {
    out
      ..writeln("  '$path': r'''")
      ..write(files[path])
      ..writeln("''',");
  }
}

String _relative(File file, Directory root) {
  final path = file.path.substring(root.path.length + 1).replaceAll(Platform.pathSeparator, '/');
  return path.endsWith('.tmpl') ? path.substring(0, path.length - '.tmpl'.length) : path;
}

String _versionOf(Directory packages, String package) {
  final pubspec = File('${packages.path}/$package/pubspec.yaml').readAsLinesSync();
  return pubspec.firstWhere((line) => line.startsWith('version: ')).substring('version: '.length).trim();
}
