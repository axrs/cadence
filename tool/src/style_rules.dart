/// The rules of `GUIDELINES.md` that the analyzer can measure, and a comparison of the results with a baseline.
///
/// The check reads the Dart files of `packages/*/lib` with `package:analyzer`, with no resolution. It skips the
/// generated files. It measures each function, method and constructor that has a name.
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/source/line_info.dart';

/// The maximum number of positional parameters of a function.
const maxPositional = 3;

/// The maximum number of lines in the body of a function.
const maxBodyLines = 20;

/// The end of the name of a generated file. The check skips these files.
const generatedSuffixes = ['.g.dart', '.freezed.dart', '.mocks.dart'];

/// A rule of the style check.
enum StyleRule {
  /// A function with more than [maxPositional] positional parameters. The value is the number of them.
  positional('positional-parameters', 'functions with more than $maxPositional positional parameters'),

  /// A function with a body of more than [maxBodyLines] lines. The value is the number of lines.
  length('function-length', 'function bodies of more than $maxBodyLines lines');

  const StyleRule(this.key, this.label);

  /// The name of the rule in the baseline.
  final String key;

  /// The description of the rule in the report.
  final String label;

  /// Gives the rule that has the [key], or `null` if no rule has it.
  static StyleRule? byKey(String key) => values.where((rule) => rule.key == key).firstOrNull;
}

/// One function that does not obey a rule.
final class StyleFinding {
  /// Makes the finding of the [rule] for the function [name] in the file [path].
  const StyleFinding(this.path, this.name, this.rule, {required this.value, required this.line});

  /// The path of the file, relative to the root of the repository, with `/` between the folders.
  final String path;

  /// The qualified name of the function, for example `App.build` or `App.new`.
  final String name;

  /// The rule that the function does not obey.
  final StyleRule rule;

  /// The value that the check measured: the number of lines or of positional parameters.
  final int value;

  /// The line of the name of the function, from 1.
  final int line;

  /// The name of the package of the file, for example `cadence` for `packages/cadence/lib/a.dart`.
  String get package => _packageOf(path);

  @override
  String toString() => '$path:$line: $name: ${rule.key} $value';
}

/// The values of the baseline: for each file, for each function, the value of each rule.
typedef StyleCounts = Map<String, Map<String, Map<String, int>>>;

/// Gives the findings of all files of `packages/*/lib` in the [root] of the repository.
List<StyleFinding> styleFindingsIn(Directory root) => [
  for (final file in _sourceFiles(root)) ...styleFindingsOf(_relative(root, file), file.readAsStringSync()),
];

/// Gives the findings of the Dart [source] of the file [path].
List<StyleFinding> styleFindingsOf(String path, String source) {
  final unit = parseString(content: source, path: path, throwIfDiagnostics: false).unit;
  final measures = _Measurer(unit.lineInfo);
  unit.accept(measures);
  return [for (final measure in measures.found) ..._findingsOf(path, measure)];
}

/// Gives the values of the [findings], as the baseline keeps them. The files and the names are in order.
StyleCounts countStyle(List<StyleFinding> findings) {
  final counts = <String, Map<String, Map<String, int>>>{};
  for (final finding in findings) {
    counts.putIfAbsent(finding.path, () => {}).putIfAbsent(finding.name, () => {})[finding.rule.key] = finding.value;
  }
  return _sorted(counts);
}

/// The result of a comparison with the baseline.
///
/// - `added` has a line for each finding that the baseline does not have, or that has a larger value now.
/// - `stale` has a line for each entry of the baseline that the check does not find now.
/// - `smaller` has a line for each entry with a smaller value now. These entries do not make the check fail.
typedef StyleComparison = ({List<String> added, List<String> stale, List<String> smaller});

/// Compares the [findings] of now with the [baseline].
StyleComparison compareStyle(StyleCounts baseline, List<StyleFinding> findings) {
  final added = <String>[];
  final smaller = <String>[];
  for (final finding in findings) {
    final before = baseline[finding.path]?[finding.name]?[finding.rule.key];
    if (before == null || finding.value > before) {
      added.add('$finding (the baseline has ${before ?? 'no entry'})');
    } else if (finding.value < before) {
      smaller.add('$finding (the baseline has $before)');
    }
  }
  return (added: added, stale: _staleEntries(baseline, countStyle(findings)), smaller: smaller);
}

/// Gives the report of the [findings]: the number for each rule, and for each package.
String styleReport(List<StyleFinding> findings) {
  final report = StringBuffer();
  for (final rule in StyleRule.values) {
    report.writeln('${findings.where((each) => each.rule == rule).length} ${rule.label}');
  }
  final packages = {for (final finding in findings) finding.package}.toList()..sort();
  for (final package in packages) {
    final own = findings.where((each) => each.package == package);
    final counts = [for (final rule in StyleRule.values) '${rule.key} ${own.where((e) => e.rule == rule).length}'];
    report.writeln('  $package: ${counts.join(', ')}');
  }
  return report.toString();
}

/// Reads the [json] of the baseline, as `jsonDecode` gives it.
StyleCounts readStyleBaseline(Object? json) => {
  if (json is Map<String, Object?>)
    for (final MapEntry(key: path, value: names) in json.entries)
      if (names is Map<String, Object?>)
        path: {
          for (final MapEntry(key: name, value: rules) in names.entries)
            if (rules is Map<String, Object?>)
              name: {
                for (final MapEntry(key: rule, value: count) in rules.entries)
                  if (count is int) rule: count,
              },
        },
};

List<File> _sourceFiles(Directory root) {
  final packages = Directory('${root.path}/packages');
  if (!packages.existsSync()) return [];
  final files = [
    for (final package in packages.listSync().whereType<Directory>())
      if (Directory('${package.path}/lib').existsSync())
        ...Directory('${package.path}/lib').listSync(recursive: true).whereType<File>().where(_isSource),
  ];
  return files..sort((a, b) => a.path.compareTo(b.path));
}

bool _isSource(File file) =>
    file.path.endsWith('.dart') && !generatedSuffixes.any((suffix) => file.path.endsWith(suffix));

String _relative(Directory root, File file) =>
    file.path.substring(root.path.length).replaceAll(r'\', '/').replaceFirst(RegExp('^/+'), '');

String _packageOf(String path) {
  final parts = path.split('/');
  return parts.length > 1 && parts.first == 'packages' ? parts[1] : path;
}

List<StyleFinding> _findingsOf(String path, _Measure measure) => [
  if (measure.positional > maxPositional)
    StyleFinding(path, measure.name, StyleRule.positional, value: measure.positional, line: measure.line),
  if (measure.bodyLines > maxBodyLines)
    StyleFinding(path, measure.name, StyleRule.length, value: measure.bodyLines, line: measure.line),
];

List<String> _staleEntries(StyleCounts baseline, StyleCounts now) => [
  for (final MapEntry(key: path, value: names) in baseline.entries)
    for (final MapEntry(key: name, value: rules) in names.entries)
      for (final rule in rules.keys)
        if (now[path]?[name]?[rule] == null) '$path: $name: $rule (the baseline has ${rules[rule]})',
];

StyleCounts _sorted(StyleCounts counts) => {
  for (final path in counts.keys.toList()..sort())
    path: {
      for (final name in counts[path]!.keys.toList()..sort())
        name: {for (final rule in counts[path]![name]!.keys.toList()..sort()) rule: counts[path]![name]![rule]!},
    },
};

/// The measures of one function.
typedef _Measure = ({String name, int line, int positional, int bodyLines});

/// Measures each function, method and constructor of a unit, with the qualified name of each.
final class _Measurer extends RecursiveAstVisitor<void> {
  _Measurer(this.lines);

  final LineInfo lines;
  final found = <_Measure>[];
  final _scope = <String>[];
  final _names = <String, int>{};

  @override
  void visitClassDeclaration(ClassDeclaration node) => _within(node.namePart.typeName.lexeme, node);

  @override
  void visitMixinDeclaration(MixinDeclaration node) => _within(node.name.lexeme, node);

  @override
  void visitEnumDeclaration(EnumDeclaration node) => _within(node.namePart.typeName.lexeme, node);

  @override
  void visitExtensionDeclaration(ExtensionDeclaration node) =>
      _within(node.name?.lexeme ?? 'extension on ${node.onClause?.extendedType.toSource()}', node);

  @override
  void visitExtensionTypeDeclaration(ExtensionTypeDeclaration node) => _within(node.namePart.typeName.lexeme, node);

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    final name = '${node.name.lexeme}${node.isSetter ? '=' : ''}';
    _within(_measure(name, node.name, (node.functionExpression.parameters, node.functionExpression.body)), node);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    final name = '${node.isOperator ? 'operator ' : ''}${node.name.lexeme}${node.isSetter ? '=' : ''}';
    _within(_measure(name, node.name, (node.parameters, node.body)), node);
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    final name = node.name?.lexeme ?? 'new';
    _within(_measure(name, node.name ?? node.typeName?.token ?? node.beginToken, (node.parameters, node.body)), node);
  }

  void _within(String name, AstNode node) {
    _scope.add(name);
    node.visitChildren(this);
    _scope.removeLast();
  }

  /// Adds the measures of a function, and gives the last part of its qualified name.
  String _measure(String name, Token at, (FormalParameterList?, FunctionBody) parts) {
    final (parameters, body) = parts;
    final unique = _unique([..._scope, name].join('.'), name);
    found.add((
      name: [..._scope, unique].join('.'),
      line: lines.getLocation(at.offset).lineNumber,
      positional: parameters?.parameters.where((each) => each.isPositional).length ?? 0,
      bodyLines: _bodyLines(body),
    ));
    return unique;
  }

  /// Gives the [name], with a number at the end if the unit has the [qualified] name already, for example `b@2`.
  String _unique(String qualified, String name) {
    final count = _names[qualified] = (_names[qualified] ?? 0) + 1;
    return count == 1 ? name : '$name@$count';
  }

  /// Counts the lines of the [body], as `GUIDELINES.md` counts them.
  ///
  /// The count starts on the line after the `{` or the `=>`. It stops on the line before the `}`, or on the line of
  /// the `;` of an expression. The blank lines and the comments are in the count.
  int _bodyLines(FunctionBody body) {
    int lineOf(Token token) => lines.getLocation(token.offset).lineNumber;
    final count = switch (body) {
      BlockFunctionBody(:final block) => lineOf(block.rightBracket) - lineOf(block.leftBracket) - 1,
      ExpressionFunctionBody(:final functionDefinition, :final endToken) =>
        lineOf(endToken) - lineOf(functionDefinition),
      _ => 0,
    };
    return count < 0 ? 0 : count;
  }
}
