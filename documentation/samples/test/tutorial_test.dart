import 'dart:io';

import 'package:test/test.dart';

/// The folder of the tutorial steps.
final _steps = Directory('../../examples/tutorial');

/// The folder of the tutorial pages.
final _pages = Directory('../tutorial');

/// Gives each file of the [step], by its path in the step, with the text of the file.
///
/// The name of the package of a step, for example `tutorial_step_02`, is `tutorial_step` in the text. Thus a file
/// that changes only in the name of its package is the same in two steps.
Map<String, String> _files(Directory step) => {
  for (final entity in step.listSync(recursive: true))
    if (entity is File && !entity.path.contains('.dart_tool'))
      entity.path.substring(step.path.length + 1).replaceAll(r'\', '/'): entity
          .readAsStringSync()
          .replaceAll('\r\n', '\n')
          .replaceAll(RegExp(r'tutorial_step_\d\d'), 'tutorial_step'),
};

/// Gives the change of each file from [before] to [after]: `New`, `Changed` or `Removed`.
Map<String, String> _changes(Map<String, String> before, Map<String, String> after) => {
  for (final MapEntry(:key, :value) in after.entries)
    if (!before.containsKey(key)) key: 'New' else if (before[key] != value) key: 'Changed',
  for (final key in before.keys)
    if (!after.containsKey(key)) key: 'Removed',
};

/// Gives the rows of the table after `<!-- files: <step> -->` in the [page]: the path and the change of each file.
Map<String, String> _table(String page, String step) {
  final start = page.indexOf('<!-- files: $step -->');
  if (start < 0) return const {};
  final table = page.substring(start).split('\n\n').first;
  return {
    for (final match in RegExp(r'^\| `([^`]+)` \| (\w+) \|', multiLine: true).allMatches(table)) match[1]!: match[2]!,
  };
}

void main() {
  final steps = [
    for (final entity in _steps.listSync())
      if (entity is Directory && RegExp(r'step_\d\d$').hasMatch(entity.path)) entity,
  ]..sort((a, b) => a.path.compareTo(b.path));

  test('the tutorial has a page for each step', () {
    expect(steps, isNotEmpty);
    for (final step in steps) {
      final number = step.path.substring(step.path.length - 2);
      expect(File('${_pages.path}/step-$number.md').existsSync(), isTrue, reason: step.path);
    }
  });

  for (var i = 0; i < steps.length; i++) {
    final name = steps[i].path.substring(steps[i].path.length - 7);
    test('the table of the page of $name gives each file that changed from the step before', () {
      final page = File('${_pages.path}/step-${name.substring(5)}.md').readAsStringSync().replaceAll('\r\n', '\n');
      final before = i == 0 ? <String, String>{} : _files(steps[i - 1]);
      expect(_table(page, name), _changes(before, _files(steps[i])));
    });
  }
}
