/// The rules of ASD-STE100 that a script can check in the comments, and a checker for them.
///
/// The checker reads the `///` and `//` comments of Dart files and the `#` comments of YAML files. It also reads the
/// literal reasons of `Because`. It skips code spans, links, URLs and the lines of `// ignore:`.
library;

import 'dart:io';

/// A rule of the check.
enum SteRule {
  /// A contraction, for example "don't" or "it's".
  contraction('contractions'),

  /// A phrasal verb, for example "find out" or "turn off".
  phrasalVerb('phrasal verbs'),

  /// The words "an other". STE uses "another".
  anOther('"an other"'),

  /// A descriptive sentence with more than [maxDescriptiveWords] words.
  longDescription('descriptive sentences over $maxDescriptiveWords words'),

  /// An instruction with more than [maxInstructionWords] words.
  longInstruction('instructions over $maxInstructionWords words'),

  /// A literal reason of `Because` with no capital letter at the start or no period at the end.
  becauseForm('Because reasons with no capital or no period');

  const SteRule(this.label);

  /// The name of the rule in the report.
  final String label;
}

/// The maximum number of words in a descriptive sentence.
const maxDescriptiveWords = 25;

/// The maximum number of words in an instruction.
const maxInstructionWords = 20;

/// One sentence or one reason that does not obey a rule.
final class SteFinding {
  /// Makes the finding of the [rule] at the [line] of the file [path].
  const SteFinding(this.path, this.line, this.rule, this.text);

  /// The path of the file, relative to the root of the repository.
  final String path;

  /// The number of the line, from 1.
  final int line;

  /// The rule that the text does not obey.
  final SteRule rule;

  /// The part of the text that the finding is about.
  final String text;

  @override
  String toString() => '$path:$line: ${rule.name}: $text';
}

/// The phrasal verbs that the check finds, with the forms of each verb.
///
/// Keep this list as the only list of phrasal verbs. Each key is a phrasal verb. Each value is the forms of its verb.
const phrasalVerbs = {
  'back up': ['back', 'backs', 'backed', 'backing'],
  'break down': ['break', 'breaks', 'broke', 'broken', 'breaking'],
  'bring up': ['bring', 'brings', 'brought', 'bringing'],
  'carry out': ['carry', 'carries', 'carried', 'carrying'],
  'clean up': ['clean', 'cleans', 'cleaned', 'cleaning'],
  'end up': ['end', 'ends', 'ended', 'ending'],
  'figure out': ['figure', 'figures', 'figured', 'figuring'],
  'fill in': ['fill', 'fills', 'filled', 'filling'],
  'fill out': ['fill', 'fills', 'filled', 'filling'],
  'find out': ['find', 'finds', 'found', 'finding'],
  'give up': ['give', 'gives', 'gave', 'given', 'giving'],
  'hand off': ['hand', 'hands', 'handed', 'handing'],
  'hand over': ['hand', 'hands', 'handed', 'handing'],
  'leave out': ['leave', 'leaves', 'left', 'leaving'],
  'look up': ['look', 'looks', 'looked', 'looking'],
  'pick up': ['pick', 'picks', 'picked', 'picking'],
  'point out': ['point', 'points', 'pointed', 'pointing'],
  'set up': ['set', 'sets', 'setting'],
  'sort out': ['sort', 'sorts', 'sorted', 'sorting'],
  'spin up': ['spin', 'spins', 'spun', 'spinning'],
  'tear down': ['tear', 'tears', 'tore', 'torn', 'tearing'],
  'turn off': ['turn', 'turns', 'turned', 'turning'],
  'turn on': ['turn', 'turns', 'turned', 'turning'],
  'wake up': ['wake', 'wakes', 'woke', 'woken', 'waking'],
  'work out': ['work', 'works', 'worked', 'working'],
};

/// The words before a verb that show that the next word is a verb: a subject, a modal verb or `to`.
const _beforeVerb = {
  'it',
  'they',
  'we',
  'you',
  'he',
  'she',
  'this',
  'that',
  'which',
  'who',
  'to',
  'will',
  'can',
  'cannot',
  'must',
  'may',
  'might',
  'should',
  'would',
  'could',
  'does',
  'do',
  'did',
  'not',
  'then',
  'and',
  'or',
  'also',
  'first',
};

/// The verbs that start an instruction. A sentence that starts with one of them, or with "Do not", is an instruction.
const _imperativeVerbs = {
  'add',
  'allow',
  'apply',
  'ask',
  'avoid',
  'begin',
  'build',
  'call',
  'change',
  'check',
  'choose',
  'close',
  'compare',
  'copy',
  'create',
  'define',
  'delete',
  'do',
  'end',
  'give',
  'keep',
  'let',
  'make',
  'mark',
  'move',
  'never',
  'open',
  'pass',
  'put',
  'read',
  'record',
  'refuse',
  'remove',
  'replace',
  'return',
  'run',
  'see',
  'select',
  'send',
  'set',
  'show',
  'skip',
  'sort',
  'start',
  'stop',
  'tell',
  'test',
  'try',
  'turn',
  'update',
  'use',
  'wait',
  'wrap',
  'write',
};

/// The words that start a condition. If an instruction has a condition, the instruction comes after the comma.
const _conditions = {'if', 'when', 'before', 'after', 'unless', 'until', 'while', 'for'};

final _contraction = RegExp(
  r"\b(?:\w+n['’]t|(?:it|that|there|what|here|he|she|who|let)['’]s|\w+['’](?:re|ve|ll|m)|(?:i|you|we|they|he|she|it)['’]d)\b",
  caseSensitive: false,
);
final _anOther = RegExp(r'\ban other\b', caseSensitive: false);
final _codeSpan = RegExp(r'`[^`]*`');
final _link = RegExp(r'\[([^\]]*)\]\([^)]*\)');
final _reference = RegExp(r'\[([^\]]*)\]');
final _quotation = RegExp(r'"[^"]*"|“[^”]*”');
final _url = RegExp(r'\b(?:https?|s3|file)://\S+');
final _sentenceEnd = RegExp(r'(?<=[.!?])\s+(?=[A-Z0-9"(\[`])');
final _word = RegExp(r'[A-Za-z0-9]');

/// One line of comment text: its number and its text, with no comment marker.
typedef CommentLine = ({int line, String text});

/// Gives the comment lines of the Dart [source], in blocks.
///
/// A block is a sequence of `///` lines or of `//` lines. The method skips the lines of `// ignore:`, the marks of
/// the samples and the lines in a string with three quotes.
List<List<CommentLine>> dartComments(String source) {
  final blocks = <List<CommentLine>>[];
  var current = <CommentLine>[];
  String? kind;
  var inString = false;
  final lines = source.split('\n');
  for (var i = 0; i < lines.length; i++) {
    // The loop keeps the index in the range of the list.
    // ignore: avoid-unsafe-collection-methods
    final raw = lines[i].trimRight();
    final quotes = "'''".allMatches(raw).length + '"""'.allMatches(raw).length;
    final wasInString = inString;
    if (quotes.isOdd) inString = !inString;
    final trimmed = raw.trimLeft();
    String? marker;
    var text = '';
    if (!wasInString && trimmed.startsWith('///')) {
      marker = '///';
      text = trimmed.substring(3);
    } else if (!wasInString && trimmed.startsWith('//')) {
      marker = '//';
      text = trimmed.substring(2);
    } else if (!wasInString && !inString) {
      final at = _trailingComment(raw);
      if (at != null) {
        marker = 'trailing';
        text = raw.substring(at + 2);
      }
    }
    final skip = marker != null && _skipped(text.trim());
    if (marker == null || skip || marker != kind || marker == 'trailing') {
      if (current.isNotEmpty) blocks.add(current);
      current = [];
      kind = skip ? null : marker;
    }
    if (marker != null && !skip) current.add((line: i + 1, text: text));
  }
  if (current.isNotEmpty) blocks.add(current);
  return blocks;
}

/// Gives the comment lines of the YAML [source], in blocks of lines that follow each other.
List<List<CommentLine>> yamlComments(String source) {
  final blocks = <List<CommentLine>>[];
  var current = <CommentLine>[];
  final lines = source.split('\n');
  for (var i = 0; i < lines.length; i++) {
    // The loop keeps the index in the range of the list.
    // ignore: avoid-unsafe-collection-methods
    final raw = lines[i].trimRight();
    final trimmed = raw.trimLeft();
    int? at;
    if (trimmed.startsWith('#')) {
      at = raw.indexOf('#');
    } else {
      final match = RegExp(r'\s#\s').firstMatch(raw);
      if (match != null && _outsideQuotes(raw.substring(0, match.start))) at = match.start + 1;
    }
    if (at == null) {
      if (current.isNotEmpty) blocks.add(current);
      current = [];
      continue;
    }
    current.add((line: i + 1, text: raw.substring(at + 1)));
  }
  if (current.isNotEmpty) blocks.add(current);
  return blocks;
}

/// Gives the index of `//` that starts a comment after code on the [line], or `null`.
int? _trailingComment(String line) {
  var index = line.indexOf(' //');
  while (index >= 0) {
    if (_outsideQuotes(line.substring(0, index)) && !line.substring(index + 1).startsWith('///')) return index + 1;
    index = line.indexOf(' //', index + 1);
  }
  return null;
}

/// Tells if the [code] closes each string that it opens.
bool _outsideQuotes(String code) => "'".allMatches(code).length.isEven && '"'.allMatches(code).length.isEven;

/// Tells if the check skips the comment [text]: an `ignore`, a sample mark or a coverage mark.
bool _skipped(String text) =>
    text.startsWith('ignore:') ||
    text.startsWith('ignore_for_file:') ||
    text.startsWith('#docregion') ||
    text.startsWith('#enddocregion') ||
    text.startsWith('coverage:');

/// Gives the paragraphs of a [block] of comment lines, each as its text and the line of each of its parts.
///
/// An empty line, a list item, a heading or a table row starts a new paragraph. The lines of a fenced code block
/// are not in a paragraph.
List<List<CommentLine>> paragraphs(List<CommentLine> block) {
  final result = <List<CommentLine>>[];
  var current = <CommentLine>[];
  var fenced = false;
  void flush() {
    if (current.isNotEmpty) result.add(current);
    current = [];
  }

  for (final line in block) {
    final text = line.text.trim();
    if (text.startsWith('```')) {
      flush();
      fenced = !fenced;
      continue;
    }
    if (fenced) continue;
    if (text.isEmpty || text.startsWith('|') || text.startsWith('#')) {
      flush();
      continue;
    }
    if (RegExp(r'^(?:[-*]|\d+\.)\s').hasMatch(text)) {
      flush();
      current.add((line: line.line, text: text.replaceFirst(RegExp(r'^(?:[-*]|\d+\.)\s+'), '')));
      continue;
    }
    current.add((line: line.line, text: text));
  }
  flush();
  return result;
}

/// Gives the [text] with each code span, link, URL and quotation replaced by one word.
///
/// A quotation in double quotes names words, for example "find out". It does not use them.
String cleaned(String text) => text
    .replaceAll(_codeSpan, 'CODE')
    .replaceAll(_quotation, 'QUOTE')
    .replaceAllMapped(_link, (match) => match.group(1) ?? '')
    .replaceAllMapped(_reference, (match) => match.group(1) ?? '')
    .replaceAll(_url, 'URL');

/// Gives the words of the [sentence]: each part between spaces with a letter or a digit.
List<String> wordsOf(String sentence) => [
  for (final part in sentence.split(RegExp(r'\s+')))
    if (_word.hasMatch(part)) part,
];

/// Tells if the [sentence] is an instruction: it starts with a verb in the imperative, after a condition if it has one.
bool isInstruction(String sentence) {
  final words = wordsOf(sentence);
  if (words.isEmpty) return false;
  var start = 0;
  // The check above keeps the index in the range of the list.
  // ignore: avoid-unsafe-collection-methods
  if (_conditions.contains(_bare(words.first)) && sentence.contains(',')) {
    final comma = words.indexWhere((word) => word.endsWith(','));
    if (comma < 0 || comma + 1 >= words.length) return false;
    start = comma + 1;
    // The check above keeps the index in the range of the list.
    // ignore: avoid-unsafe-collection-methods
  } else if (!RegExp('^[A-Z]').hasMatch(words.first)) {
    return false;
  }
  // The checks above keep the index in the range of the list.
  // ignore: avoid-unsafe-collection-methods
  return _imperativeVerbs.contains(_bare(words[start]));
}

/// Gives the [word] in lowercase, with no punctuation.
String _bare(String word) => word.toLowerCase().replaceAll(RegExp('[^a-z]'), '');

/// Gives the phrasal verbs in the [sentence] that are verbs.
///
/// A phrasal verb is a verb at the start of the sentence, or after a subject, a modal verb or `to`.
List<String> phrasalVerbsIn(String sentence) {
  final words = [for (final word in wordsOf(sentence)) _bare(word)];
  final found = <String>[];
  for (final MapEntry(key: phrase, value: forms) in phrasalVerbs.entries) {
    // `split` always gives one item or more, so the list is not empty.
    // ignore: avoid-unsafe-collection-methods
    final particle = phrase.split(' ').last;
    for (var i = 0; i + 1 < words.length; i++) {
      // The loop keeps the indexes in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      if (!forms.contains(words[i]) || words[i + 1] != particle) continue;
      // ignore: avoid-unsafe-collection-methods
      if (i == 0 || _beforeVerb.contains(words[i - 1])) found.add(phrase);
    }
  }
  return found;
}

/// Gives the findings of the comment [blocks] of the file [path].
List<SteFinding> commentFindings(String path, List<List<CommentLine>> blocks) {
  final findings = <SteFinding>[];
  for (final block in blocks) {
    for (final paragraph in paragraphs(block)) {
      // Join the lines, and keep the offset where each line starts.
      final starts = <(int, int)>[];
      final buffer = StringBuffer();
      for (final part in paragraph) {
        starts.add((buffer.length, part.line));
        buffer
          ..write(part.text)
          ..write(' ');
      }
      final text = buffer.toString();
      // The list of starts always has the first line.
      // ignore: avoid-unsafe-collection-methods
      int lineAt(int offset) => starts.lastWhere((start) => start.$1 <= offset, orElse: () => starts.first).$2;
      var offset = 0;
      for (final raw in text.split(_sentenceEnd)) {
        final at = text.indexOf(raw, offset);
        offset = at < 0 ? offset : at + raw.length;
        final line = lineAt(at < 0 ? 0 : at);
        final sentence = cleaned(raw.trim());
        if (sentence.isEmpty) continue;
        final excerpt = raw.trim().length > 80 ? '${raw.trim().substring(0, 77)}...' : raw.trim();
        for (final match in _contraction.allMatches(sentence)) {
          findings.add(SteFinding(path, line, .contraction, match.group(0) ?? ''));
        }
        for (final phrase in phrasalVerbsIn(sentence)) {
          findings.add(SteFinding(path, line, .phrasalVerb, '$phrase: $excerpt'));
        }
        if (_anOther.hasMatch(sentence)) findings.add(SteFinding(path, line, .anOther, excerpt));
        final count = wordsOf(sentence).length;
        if (isInstruction(sentence)) {
          if (count > maxInstructionWords) {
            findings.add(SteFinding(path, line, .longInstruction, '$count words: $excerpt'));
          }
        } else if (count > maxDescriptiveWords) {
          findings.add(SteFinding(path, line, .longDescription, '$count words: $excerpt'));
        }
      }
    }
  }
  return findings;
}

final _because = RegExp(
  r'''Because\(\s*((?:r?'(?:[^'\\\n]|\\.)*'\s*|r?"(?:[^"\\\n]|\\.)*"\s*)+)[,)]''',
);
final _literal = RegExp(r'''r?'((?:[^'\\\n]|\\.)*)'|r?"((?:[^"\\\n]|\\.)*)"''');
final _reasonAtEnd = RegExp(r'\$\{?[\w.]*reason\}?$', caseSensitive: false);
final _namePrefix = RegExp(r'^[^\s:]+: ');

/// Gives the findings of the literal reasons of `Because` in the Dart [source] of the file [path].
///
/// A reason must start with a capital letter and end with a period. These reasons are exceptions:
///
/// - After a `name: ` prefix, the reason can start with a lowercase letter.
/// - A reason can start with an interpolation and more text. The interpolation gives the name of a value.
/// - A reason can end with the interpolation of another reason, for example `$reason`. That reason has the period.
List<SteFinding> becauseFindings(String path, String source) {
  final findings = <SteFinding>[];
  for (final match in _because.allMatches(source)) {
    final text = [
      for (final literal in _literal.allMatches(match.group(1) ?? '')) literal.group(1) ?? literal.group(2) ?? '',
    ].join();
    final line = '\n'.allMatches(source.substring(0, match.start)).length + 1;
    final rest = text.replaceFirst(_namePrefix, '');
    final interpolation = RegExp(r'^(?:\$\{[^}]*\}|\$\w+)').firstMatch(rest);
    final capital =
        rest != text || RegExp('^[A-Z]').hasMatch(rest) || (interpolation != null && interpolation.end < rest.length);
    final period = RegExp(r'[.?!]$').hasMatch(text.trimRight()) || _reasonAtEnd.hasMatch(text);
    if (!capital || !period) {
      findings.add(SteFinding(path, line, .becauseForm, "'$text'"));
    }
  }
  return findings;
}

/// Gives the findings of the file at [path] with the [source]. A `.g.dart` file gives no findings.
List<SteFinding> fileFindings(String path, String source) {
  if (path.endsWith('.g.dart')) return const [];
  if (path.endsWith('.dart')) {
    return [...commentFindings(path, dartComments(source)), ...becauseFindings(path, source)];
  }
  if (path.endsWith('.yaml') || path.endsWith('.yml')) return commentFindings(path, yamlComments(source));
  return const [];
}

/// The folders that the check reads, relative to the root of the repository.
const steFolders = ['tool', 'documentation/samples/lib'];

/// Gives the findings of each Dart and YAML file in `packages/*/lib`, `tool` and `documentation/samples/lib` of
/// [root], sorted by path and line.
List<SteFinding> steFindingsIn(Directory root) {
  final base = root.absolute.path.replaceAll(r'\', '/');
  final folders = [
    for (final entity in Directory('$base/packages').listSync()..sort((a, b) => a.path.compareTo(b.path)))
      if (entity is Directory && Directory('${entity.path}/lib').existsSync()) Directory('${entity.path}/lib'),
    for (final folder in steFolders)
      if (Directory('$base/$folder').existsSync()) Directory('$base/$folder'),
  ];
  final findings = <SteFinding>[];
  for (final folder in folders) {
    for (final entity in folder.listSync(recursive: true)) {
      final path = entity.path.replaceAll(r'\', '/');
      if (entity is! File || path.contains('/.dart_tool/') || path.contains('/build/')) continue;
      final relative = path.startsWith('$base/') ? path.substring(base.length + 1) : path;
      findings.addAll(fileFindings(relative, entity.readAsStringSync().replaceAll('\r\n', '\n')));
    }
  }
  return findings..sort((a, b) {
    final byPath = a.path.compareTo(b.path);
    return byPath != 0 ? byPath : a.line.compareTo(b.line);
  });
}

/// Gives the report of the [findings]: the count of each rule, and the first [first] findings of each rule.
///
/// If [first] is `null`, the report has each finding.
String steReport(List<SteFinding> findings, {int? first = 10}) {
  final out = StringBuffer();
  for (final rule in SteRule.values) {
    final found = findings.where((finding) => finding.rule == rule).toList();
    out.writeln('${rule.label}: ${found.length}');
    for (final finding in first == null ? found : found.take(first)) {
      out.writeln('  $finding');
    }
    if (first != null && found.length > first) out.writeln('  ... and ${found.length - first} more (give --all)');
  }
  return out.toString();
}
