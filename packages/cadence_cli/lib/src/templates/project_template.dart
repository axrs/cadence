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

/// The path of the CI workflow of a project.
const _workflow = '.github/workflows/ci.yaml';

/// The GitHub repository of cadence, which the CI workflow of a project on a checkout checks out.
const cadenceRepository = 'axrs/cadence';

/// The section of `README.md` of a project on the packages of a checkout of cadence.
const _checkoutReadme =
    '''## The packages of cadence

The cadence packages are not on pub.dev yet. `cadence create --cadence-path` wrote `pubspec_overrides.yaml` with the
paths of the checkout of cadence on this machine, and the path of the plugin `cadence_lints` in
`analysis_options.yaml`. Git ignores `pubspec_overrides.yaml`.

On another machine, clone https://github.com/$cadenceRepository. Then write `pubspec_overrides.yaml` with the paths of
that checkout, and change the path of the plugin. The CI workflow does the same with a checkout next to the project.
''';

/// Gives the CI workflow of the project [name] on a checkout of cadence, with an override for each of the [packages].
///
/// The workflow checks out the repository [cadenceRepository] next to the project, and writes `pubspec_overrides.yaml`
/// with the paths of that checkout. It also changes the path of the plugin `cadence_lints`, and activates
/// `cadence_cli` from the checkout.
///
/// The checkout of cadence is at the commit [ref], the commit of the local checkout that made the project. A later
/// push to cadence thus does not run in the CI of the project. If [ref] is `null`, the workflow tells the reader to
/// add it. The workflow can only read the repository, and the checkouts do not keep the token of the project.
String checkoutWorkflow(String name, Iterable<String> packages, {String? ref}) =>
    '''
# Runs the checks of the $name service on each push and pull request.
#
# The cadence packages are not on pub.dev yet. The workflow checks out cadence next to the project, and uses its
# packages. If the repository of cadence is private, give the checkout a token.
#
# Each action is pinned by a full commit SHA, because a tag can move to other code. The comment gives the version.
name: ci

on:
  push:
  pull_request:

# The job only reads the repository.
permissions:
  contents: read

jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: $_checkoutAction
        with:
          persist-credentials: false
      - uses: $_checkoutAction
        with:
          repository: $cadenceRepository
${ref == null ? '          # Add the commit of cadence to use, for example ref: <commit>. Else each run uses the newest commit.' : '          ref: $ref'}
          path: .cadence
          persist-credentials: false
      - name: Use the packages of the checkout of cadence
        run: |
          mv .cadence ../cadence
          {
            echo 'dependency_overrides:'
            for package in ${(packages.toList()..sort()).join(' ')}; do
              printf '  %s:\\n    path: ../cadence/packages/%s\\n' "\$package" "\$package"
            done
          } > pubspec_overrides.yaml
          sed -i "s#path: .*/packages/cadence_lints#path: \$(dirname "\$PWD")/cadence/packages/cadence_lints#" analysis_options.yaml
      - uses: dart-lang/setup-dart@2286a0c042b44434fe26d292bbce8d34f7ec662b # v1.8.2
      - run: dart pub get
      - run: dart analyze
      - run: dart format --output=none --set-exit-if-changed .
      - run: dart pub global activate --source path ../cadence/packages/cadence_cli
      - run: cadence check
        working-directory: ${name}_service
      - run: dart test
        working-directory: ${name}_service
''';

/// The action `actions/checkout`, pinned by its commit SHA.
const _checkoutAction = 'actions/checkout@11d5960a326750d5838078e36cf38b85af677262 # v4.4.0';

/// The pattern of the name of a service: snake case that starts with a letter.
final _namePattern = RegExp(r'^[a-z][a-z0-9]*(_[a-z0-9]+)*$');

/// Puts the service [name] in the [template], and gives the text of each file by its path.
///
/// The file `gitignore` becomes `.gitignore`. If you give [overrides], the project uses the packages of a checkout
/// of cadence, not the packages of pub.dev:
///
/// - The file `pubspec_overrides.yaml` gets a path for each package. Git ignores the file, because the paths are
///   paths of this machine.
/// - If [overrides] has `cadence_lints`, the plugin in `analysis_options.yaml` gets its path in place of its version.
/// - The CI workflow checks out cadence next to the project, at the commit [cadenceRef], and writes its own
///   `pubspec_overrides.yaml` with the paths of that checkout.
/// - The `README.md` tells a person on another machine to do the same.
///
/// If [name] is not snake case, the result is a `Fail` with `InvalidFormat`. This function does not throw.
Checked<Map<String, String>> renderTemplate(
  ProjectTemplate template,
  String name, {
  Map<String, String> overrides = const {},
  String? cadenceRef,
}) {
  if (!_namePattern.hasMatch(name)) {
    return Fail(
      Issues.single(
        const InvalidFormat(Format.pattern('snake_case')),
        hint: Because('The name $name is not snake case. Use a name such as my_notes.'),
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
    files['pubspec_overrides.yaml'] = [
      '# The packages of the checkout of cadence on this machine. Git ignores this file. See README.md.',
      'dependency_overrides:',
      for (final MapEntry(key: package, value: path) in overrides.entries) ...['  $package:', '    path: $path'],
      '',
    ].join('\n');
    if (files['.gitignore'] case final ignored?) {
      files['.gitignore'] = '${ignored.trimRight()}\npubspec_overrides.yaml\n';
    }
    if (files.containsKey(_workflow)) files[_workflow] = checkoutWorkflow(name, overrides.keys, ref: cadenceRef);
    if (files['README.md'] case final readme?) files['README.md'] = '${readme.trimRight()}\n\n$_checkoutReadme';
  }
  if ((overrides['cadence_lints'], files['analysis_options.yaml']) case (final path?, final options?)) {
    files['analysis_options.yaml'] = options.replaceFirstMapped(
      _pluginVersion,
      (match) => '${match[1] ?? ''}path: $path',
    );
  }
  return Pass(files);
}
