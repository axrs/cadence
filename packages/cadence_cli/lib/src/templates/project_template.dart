/// The project templates of `cadence create`, and the function that fills them in.
library;

import 'package:cadence_contract/cadence_contract.dart';

/// A project template: the text of each file, by its path.
///
/// The paths and the texts have three placeholders. `__name__` is the name of the service in snake case, for
/// example `my_notes`. `__Name__` is the name in Pascal case, `MyNotes`. `__nameCamel__` is the name in camel case,
/// `myNotes`.
final class ProjectTemplate {
  /// Makes the template [runtime] with the [files].
  const ProjectTemplate(this.runtime, this.files);

  /// The runtime of the template, for example `shelf`.
  final String runtime;

  /// The text of each file, by its path. A path uses `/` between its parts.
  final Map<String, String> files;
}

/// The version of the plugin `cadence_lints` in `analysis_options.yaml`, with its indent in group 1.
final _pluginVersion = RegExp(r'(?<=  cadence_lints:\n)(\s+)version: \S+');

/// The pattern of the name of a service: snake case that starts with a letter.
final _namePattern = RegExp(r'^[a-z][a-z0-9]*(_[a-z0-9]+)*$');

/// Fills in the [template] with the service [name], and gives the text of each file by its path.
///
/// The file `gitignore` becomes `.gitignore`. If you give [overrides], the `pubspec.yaml` of the workspace gets a
/// `dependency_overrides` section with a path for each package. Use it to try a template against packages that
/// are not on pub.dev. If [overrides] has `cadence_lints`, the plugin in `analysis_options.yaml` gets its path in
/// place of its version.
///
/// If [name] is not snake case, the result is a `Fail` with `InvalidFormat`. This function does not throw.
Checked<Map<String, String>> renderTemplate(
  ProjectTemplate template,
  String name, {
  Map<String, String> overrides = const {},
}) {
  if (!_namePattern.hasMatch(name)) {
    return Fail(
      Issues.single(
        const InvalidFormat(Format.pattern('snake_case')),
        hint: Because('the name $name is not snake case, for example my_notes'),
      ),
    );
  }
  final parts = name.split('_');
  final pascal = parts.map((part) => '${part[0].toUpperCase()}${part.substring(1)}').join();
  final camel = '${pascal[0].toLowerCase()}${pascal.substring(1)}';
  String fill(String text) =>
      text.replaceAll('__nameCamel__', camel).replaceAll('__Name__', pascal).replaceAll('__name__', name);
  final files = <String, String>{};
  for (final MapEntry(key: path, value: text) in template.files.entries) {
    final target = fill(path == 'gitignore' ? '.gitignore' : path);
    files[target] = fill(text);
  }
  if (overrides.isNotEmpty) {
    final lines = [
      '',
      'dependency_overrides:',
      for (final MapEntry(key: package, value: path) in overrides.entries) ...['  $package:', '    path: $path'],
      '',
    ];
    files['pubspec.yaml'] = '${files['pubspec.yaml']!.trimRight()}\n${lines.join('\n')}';
  }
  if ((overrides['cadence_lints'], files['analysis_options.yaml']) case (final path?, final options?)) {
    files['analysis_options.yaml'] = options.replaceFirstMapped(
      _pluginVersion,
      (match) => '${match[1] ?? ''}path: $path',
    );
  }
  return Pass(files);
}
