/// Writes `lib/src/templates/shelf_template.g.dart` from the files in the folder `template`.
///
/// The name of each file of the template ends with `.tmpl`, so that the tools of this workspace do not read the
/// files as code or as packages. The script removes the `.tmpl`.
///
/// Run `dart run tool/bundle_templates.dart` in `packages/cadence_cli` after you change a file of the template. The
/// CLI cannot read the folder `template` after `dart pub global activate`, so it keeps the texts in code. The
/// script also puts the current version of each cadence package in place of `{{package}}`.
///
/// The folders `template/shelf_postgres`, `template/shelf_sqlite`, `template/dart_frog`, `template/lambda`,
/// `template/server` and `template/relic` have only the files that their template adds or changes. Each one is the shelf template with these files. The file `remove.txt` of a folder lists the files of
/// the shelf template that the template does not have, one path on each line.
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
  final postgres = _overlay(shelf, Directory('${templates.path}/shelf_postgres'), packages);
  final sqlite = _overlay(shelf, Directory('${templates.path}/shelf_sqlite'), packages);
  final dartFrog = _overlay(shelf, Directory('${templates.path}/dart_frog'), packages);
  final lambda = _overlay(shelf, Directory('${templates.path}/lambda'), packages);
  final server = _overlay(shelf, Directory('${templates.path}/server'), packages);
  final relic = _overlay(shelf, Directory('${templates.path}/relic'), packages);
  final out = StringBuffer()
    ..writeln('// GENERATED CODE. Do not change this file. Run tool/bundle_templates.dart to write it again.')
    ..writeln()
    ..writeln("import 'project_template.dart';")
    ..writeln()
    ..writeln('/// The version of `cadence_cli`, from its `pubspec.yaml`. `cadence --version` writes it.')
    ..writeln("const cliVersion = '${_versionOf(packages, 'cadence_cli')}';")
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
  out
    ..writeln('});')
    ..writeln()
    ..writeln('/// The template of a service on shelf with SQLite, for `cadence create --db sqlite`.')
    ..writeln("const shelfSqliteTemplate = ProjectTemplate('shelf', {");
  _writeFiles(out, sqlite);
  out
    ..writeln('});')
    ..writeln()
    ..writeln('/// The template of a service on dart_frog, for `cadence create --runtime dart_frog`.')
    ..writeln("const dartFrogTemplate = ProjectTemplate('dart_frog', {");
  _writeFiles(out, dartFrog);
  out
    ..writeln('});')
    ..writeln()
    ..writeln('/// The template of a service on AWS Lambda, for `cadence create --runtime lambda`.')
    ..writeln("const lambdaTemplate = ProjectTemplate('lambda', {");
  _writeFiles(out, lambda);
  out
    ..writeln('});')
    ..writeln()
    ..writeln('/// The template of a service on the cadence HTTP server, for `cadence create --runtime server`.')
    ..writeln("const serverTemplate = ProjectTemplate('server', {");
  _writeFiles(out, server);
  out
    ..writeln('});')
    ..writeln()
    ..writeln('/// The template of a service on relic, for `cadence create --runtime relic`.')
    ..writeln("const relicTemplate = ProjectTemplate('relic', {");
  _writeFiles(out, relic);
  out.writeln('});');
  return out.toString();
}

/// Gives the [base] files without the files of `remove.txt` in [folder], and with the files of [folder].
Map<String, String> _overlay(Map<String, String> base, Directory folder, Directory packages) {
  final remove = File('${folder.path}/remove.txt');
  final removed = remove.existsSync()
      ? remove.readAsLinesSync().where((line) => line.trim().isNotEmpty).toSet()
      : <String>{};
  final files = _filesOf(folder, packages)..remove('remove.txt');
  return {
    for (final MapEntry(:key, :value) in base.entries)
      if (!removed.contains(key)) key: value,
    ...files,
  };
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
