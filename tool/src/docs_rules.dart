/// The rules of `tool/check_docs.dart`: the links, the anchors and the indexes of the documentation.
library;

import 'dart:io';

/// One problem in a Markdown file.
final class DocProblem {
  /// Makes the problem.
  const DocProblem(this.path, this.line, this.message);

  /// The path of the file, relative to the root of the repository, with `/`.
  final String path;

  /// The number of the line, from 1.
  final int line;

  /// What is wrong.
  final String message;

  @override
  String toString() => '$path:$line: $message';
}

/// One link in a Markdown file.
final class DocLink {
  /// Makes the link.
  const DocLink(this.target, this.line);

  /// The target of the link, as the file has it.
  final String target;

  /// The number of the line, from 1.
  final int line;
}

final _inline = RegExp(r'\[[^\]]*\]\(\s*(?:<([^>]+)>|([^)\s]+))(?:\s+"[^"]*")?\s*\)');
final _reference = RegExp(r'^\s{0,3}\[[^\]]+\]:\s*<?(\S+?)>?(?:\s+.*)?$');
final _heading = RegExp(r'^\s{0,3}#{1,6}\s+(.*?)\s*#*\s*$');
final _anchorTag = RegExp(r'''<a\s+(?:id|name)=["']([^"']+)["']''');

/// Gives the links of the Markdown [text]. Links in a fenced code block or in inline code are not links.
List<DocLink> linksOf(String text) {
  final links = <DocLink>[];
  var fenced = false;
  final lines = text.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.trimLeft().startsWith('```') || line.trimLeft().startsWith('~~~')) {
      fenced = !fenced;
      continue;
    }
    if (fenced) continue;
    final plain = line.replaceAll(RegExp('`[^`]*`'), '');
    for (final match in _inline.allMatches(plain)) {
      links.add(DocLink((match[1] ?? match[2])!, i + 1));
    }
    if (_reference.firstMatch(plain) case final match?) links.add(DocLink(match[1]!, i + 1));
  }
  return links;
}

/// Gives the anchors of the Markdown [text], as GitHub makes them from the headings, and the `<a id>` tags.
///
/// GitHub writes a heading in lower case. It removes each character that is not a letter, a digit, a space, `-` or
/// `_`. Then it changes each space to `-`. A second heading with the same anchor gets `-1`, the third `-2`.
Set<String> anchorsOf(String text) {
  final anchors = <String>{};
  final seen = <String, int>{};
  var fenced = false;
  for (final line in text.split('\n')) {
    if (line.trimLeft().startsWith('```') || line.trimLeft().startsWith('~~~')) {
      fenced = !fenced;
      continue;
    }
    if (fenced) continue;
    for (final match in _anchorTag.allMatches(line)) {
      anchors.add(match[1]!);
    }
    final heading = _heading.firstMatch(line);
    if (heading == null) continue;
    final slug = slugOf(heading[1]!);
    final count = seen[slug] ?? 0;
    seen[slug] = count + 1;
    anchors.add(count == 0 ? slug : '$slug-$count');
  }
  return anchors;
}

/// Gives the anchor that GitHub makes from the text of a [heading].
///
/// GitHub removes an HTML tag, but keeps the text of a code span. Thus `` `trace <requestId>` `` gives
/// `trace-requestid`.
String slugOf(String heading) {
  final text = heading
      .replaceAllMapped(RegExp(r'\[([^\]]*)\]\([^)]*\)'), (match) => match[1]!)
      .splitMapJoin(
        RegExp('`[^`]*`'),
        onMatch: (match) => match[0]!,
        onNonMatch: (text) => text.replaceAll(RegExp('<[^>]+>'), ''),
      )
      .toLowerCase();
  return text.replaceAll(RegExp(r'[^\p{L}\p{N} _-]', unicode: true), '').replaceAll(' ', '-');
}

/// Gives the problems of each Markdown file of the documentation under [root].
///
/// The files are each `.md` file in `documentation/`, the `README.md` of the root, and the `README.md` of each
/// package and example.
///
/// - A relative link must name a file or a folder that exists.
/// - An anchor must be a heading or an `<a id>` of its file.
/// - A block after `<!-- sample: <file>#<region> -->` must be equal to the region of the file (see
///   [sampleProblems]). In a page of `documentation/`, the file is relative to `documentation/samples`. In a
///   `README.md` out of `documentation/`, the file is relative to the folder of the `README.md`.
/// - Each Dart block of the root `README.md`, and of the `README.md` and `example/README.md` of each package,
///   must have a sample mark (see [unmarkedDartBlocks]). Thus the checks build each Dart block that pub.dev shows.
/// - Each page in `documentation/` must be in an index: the `README.md` of its folder links to it. The `README.md`
///   of a folder must be in the `README.md` of the folder above. `documentation/README.md` is the home page.
List<DocProblem> checkDocs(Directory root) {
  final files = [
    ..._markdownIn(Directory('${root.path}/documentation')),
    for (final file in [
      File('${root.path}/README.md'),
      for (final folder in ['packages', 'examples']) ..._readmesIn(Directory('${root.path}/$folder')),
    ])
      if (file.existsSync()) file,
  ];
  final problems = <DocProblem>[];
  final anchors = <String, Set<String>>{};
  Set<String> anchorsAt(File file) => anchors[file.absolute.path] ??= anchorsOf(file.readAsStringSync());
  for (final file in files) {
    final path = _relative(root, file);
    for (final link in linksOf(file.readAsStringSync())) {
      final target = link.target;
      if (RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:').hasMatch(target) || target.startsWith('/')) continue;
      final hash = target.indexOf('#');
      final filePart = _decoded(hash < 0 ? target : target.substring(0, hash));
      if (filePart == null) {
        problems.add(DocProblem(path, link.line, 'the link $target has a percent escape that is not correct'));
        continue;
      }
      final anchor = hash < 0 ? null : target.substring(hash + 1);
      final resolved = filePart.isEmpty ? file : File(_join(file.parent.path, filePart));
      final exists = filePart.isEmpty || resolved.existsSync() || Directory(resolved.path).existsSync();
      if (!exists) {
        problems.add(DocProblem(path, link.line, 'the link $target names no file'));
        continue;
      }
      if (anchor != null && anchor.isNotEmpty && resolved.path.endsWith('.md') && resolved.existsSync()) {
        if (!anchorsAt(resolved).contains(anchor)) {
          problems.add(
            DocProblem(path, link.line, 'the link $target names no heading of ${_relative(root, resolved)}'),
          );
        }
      }
    }
  }
  final samples = Directory('${root.path}/documentation/samples');
  for (final file in files) {
    final path = _relative(root, file);
    final text = file.readAsStringSync();
    final page = path.startsWith('documentation/');
    for (final (:line, :message) in sampleProblems(text, page ? samples : file.parent)) {
      problems.add(DocProblem(path, line, message));
    }
    // A Dart block of a README that pub.dev shows must come from a sample, as on a page of the documentation.
    if (path == 'README.md' || path.startsWith('packages/')) {
      for (final line in unmarkedDartBlocks(text)) {
        problems.add(
          DocProblem(
            path,
            line,
            'the Dart block has no sample mark: put its code in a region of documentation/samples, and write '
            '<!-- sample: <file>#<region> --> before the block',
          ),
        );
      }
    }
  }
  final home = _normal(File('${root.path}/documentation/README.md').absolute.path);
  for (final file in _markdownIn(Directory('${root.path}/documentation'))) {
    final page = _normal(file.absolute.path);
    if (page == home) continue;
    final name = file.uri.pathSegments.last;
    final index = name == 'README.md'
        ? File('${file.parent.parent.path}/README.md')
        : File('${file.parent.path}/README.md');
    final indexed =
        index.existsSync() &&
        linksOf(index.readAsStringSync()).any((link) {
          final filePart = _decoded(link.target.split('#').first);
          if (filePart == null || filePart.isEmpty || filePart.contains(':')) return false;
          final target = _normal(File(_join(index.parent.path, filePart)).absolute.path);
          return target == page || (name == 'README.md' && target == _normal(file.parent.absolute.path));
        });
    if (!indexed) {
      problems.add(
        DocProblem(_relative(root, file), 1, 'the page is in no index: link it from ${_relative(root, index)}'),
      );
    }
  }
  return problems;
}

/// Gives the [text] with its percent escapes decoded, or `null` if an escape is not correct.
String? _decoded(String text) {
  try {
    return Uri.decodeFull(text);
  } on ArgumentError {
    return null;
  }
}

final _sampleMark = RegExp(r'^\s*<!--\s*sample:\s*(\S+?)#(\S+)\s*-->\s*$');

/// Gives the problems of the samples of the Markdown [text]. The paths of the source files are relative to the
/// [samples] folder.
///
/// A sample is a fenced code block after the line `<!-- sample: <file>#<region> -->`, with only blank lines
/// between. The file is relative to [samples]. In the file, the region starts after `// #docregion <region>` and
/// stops before `// #enddocregion <region>`. A SQL file uses `--` in place of `//`. The check removes the lines of other regions, and the indent that
/// each line of the region has. The block must be equal to the region.
List<({int line, String message})> sampleProblems(String text, Directory samples) {
  final problems = <({int line, String message})>[];
  final lines = text.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final mark = _sampleMark.firstMatch(lines[i]);
    if (mark == null) continue;
    final (file, region) = (mark[1]!, mark[2]!);
    var start = i + 1;
    while (start < lines.length && lines[start].trim().isEmpty) {
      start++;
    }
    if (start >= lines.length || !lines[start].trimLeft().startsWith('```')) {
      problems.add((line: i + 1, message: 'the sample $file#$region has no code block after it'));
      continue;
    }
    var end = start + 1;
    while (end < lines.length && !lines[end].trimLeft().startsWith('```')) {
      end++;
    }
    final block = lines.sublist(start + 1, end).join('\n').trimRight();
    final source = File('${samples.path}/$file');
    if (!source.existsSync()) {
      problems.add((line: i + 1, message: 'the sample $file#$region names no file'));
      continue;
    }
    final expected = regionOf(source.readAsStringSync(), region);
    if (expected == null) {
      problems.add((line: i + 1, message: 'the sample $file#$region names no region of the file'));
    } else if (expected != block) {
      problems.add((line: start + 1, message: 'the sample $file#$region is not equal to its source'));
    }
  }
  return problems;
}

/// Gives the line of each fenced Dart block of the Markdown [text] that has no sample mark before it, from 1.
///
/// A block is a Dart block if its fence has the language `dart`. The mark is the line
/// `<!-- sample: <file>#<region> -->`, with only blank lines between the mark and the block.
List<int> unmarkedDartBlocks(String text) {
  final lines = text.split('\n');
  final unmarked = <int>[];
  var fenced = false;
  String? previous;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.startsWith('```') || line.startsWith('~~~')) {
      if (!fenced && line.substring(3).trim() == 'dart' && !(previous != null && _sampleMark.hasMatch(previous))) {
        unmarked.add(i + 1);
      }
      fenced = !fenced;
      previous = line;
      continue;
    }
    if (fenced || line.isEmpty) continue;
    previous = line;
  }
  return unmarked;
}

/// Gives the text of the region [name] of the [source], or `null` if the source has no such region.
///
/// The text has no lines of region marks, no indent that each line has, and no blank lines at the end.
String? regionOf(String source, String name) {
  final mark = RegExp(r'^\s*(?://|--)\s*#(end)?docregion\s+(\S+)\s*$');
  final lines = source.split('\n');
  bool isMark(String line, {required bool end}) {
    final found = mark.firstMatch(line);
    return found != null && (found[1] != null) == end && found[2] == name;
  }

  final start = lines.indexWhere((line) => isMark(line, end: false));
  if (start < 0) return null;
  final end = lines.indexWhere((line) => isMark(line, end: true), start);
  if (end < 0) return null;
  final body = [
    for (final line in lines.sublist(start + 1, end))
      if (!mark.hasMatch(line)) line.trimRight(),
  ];
  final indent = body
      .where((line) => line.isNotEmpty)
      .map((line) => line.length - line.trimLeft().length)
      .fold<int?>(null, (least, n) => least == null || n < least ? n : least);
  return [for (final line in body) line.isEmpty ? line : line.substring(indent ?? 0)].join('\n').trimRight();
}

List<File> _markdownIn(Directory directory) => directory.existsSync()
    ? (directory.listSync(recursive: true).whereType<File>().where((file) => file.path.endsWith('.md')).toList()
        ..sort((a, b) => a.path.compareTo(b.path)))
    : const [];

List<File> _readmesIn(Directory directory) => directory.existsSync()
    ? [
        for (final entry in directory.listSync()..sort((a, b) => a.path.compareTo(b.path)))
          if (entry is Directory) ...[
            File('${entry.path}/README.md'),
            // The example page of a package, which pub.dev shows in its Example tab.
            if (File('${entry.path}/example/README.md').existsSync()) File('${entry.path}/example/README.md'),
          ],
      ]
    : const [];

String _join(String folder, String relative) => '$folder/$relative';

/// Gives the [path] with `/`, with no `.` or `..` parts, and with no `/` at the end.
String _normal(String path) {
  final parts = <String>[];
  for (final part in path.replaceAll(r'\', '/').split('/')) {
    if (part == '.' || (part.isEmpty && parts.isNotEmpty)) continue;
    if (part == '..' && parts.isNotEmpty) {
      parts.removeLast();
    } else {
      parts.add(part);
    }
  }
  return parts.join('/');
}

String _relative(Directory root, File file) {
  final base = _normal(root.absolute.path);
  final path = _normal(file.absolute.path);
  return path.startsWith('$base/') ? path.substring(base.length + 1) : path;
}
