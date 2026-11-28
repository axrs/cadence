/// The rules of `GUIDELINES.md` that the analyzer can find, and a comparison of the results with a baseline.
///
/// The check reads the Dart files of `packages/*/lib` with `package:analyzer`, with no resolution. It skips the
/// generated files. Some rules make the check fail, and the baseline keeps the known findings of these rules. The
/// other rules give warnings only.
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

/// The maximum number of lines in a file. A longer file gives a warning.
const maxFileLines = 300;

/// The maximum number of public members of a class. A class with more members gives a warning.
const maxPublicMembers = 10;

/// The end of the name of a generated file. The check skips these files.
const generatedSuffixes = ['.g.dart', '.freezed.dart', '.mocks.dart'];

/// The name of a finding that is about a full file.
const fileName = '(file)';

/// A rule of the style check.
enum StyleRule {
  /// A function with more than [maxPositional] positional parameters. The value is the number of them.
  positional('positional-parameters', 'functions with more than $maxPositional positional parameters'),

  /// A function with a body of more than [maxBodyLines] lines. The value is the number of lines.
  length('function-length', 'function bodies of more than $maxBodyLines lines'),

  /// A setter. The value is 1.
  setter('setter', 'setters'),

  /// An instance field that is not `final`. The value is 1.
  mutableField('mutable-field', 'instance fields that are not final'),

  /// An `else` after a branch that ends in `return`. The value is the number of them in the function.
  elseAfterReturn('else-after-return', 'else branches after a branch that ends in return'),

  /// The type `dynamic`. The value is the number of them in the file.
  dynamic('dynamic', 'uses of dynamic', fails: false, counts: true),

  /// The `!` operator or the `!` pattern. The value is the number of them in the file.
  nullAssertion('null-assertion', 'uses of the ! operator', fails: false, counts: true),

  /// A file of more than [maxFileLines] lines. The value is the number of lines.
  fileLength('file-length', 'files of more than $maxFileLines lines', fails: false),

  /// A class with more than [maxPublicMembers] public members. The value is the number of them.
  publicMembers('public-members', 'classes with more than $maxPublicMembers public members', fails: false);

  const StyleRule(this.key, this.label, {this.fails = true, this.counts = false});

  /// The name of the rule in the baseline and in the report.
  final String key;

  /// The description of the rule in the report.
  final String label;

  /// If `true`, a new finding of the rule makes the check fail. If `false`, the rule gives a warning only.
  final bool fails;

  /// If `true`, the value of a finding is a number of uses, and the report gives the sum of the values.
  final bool counts;
}

/// One function, field, class or file that does not obey a rule.
final class StyleFinding {
  /// Makes the finding of the [rule] for the declaration [name] in the file [path].
  const StyleFinding(this.path, this.name, this.rule, {required this.value, required this.line});

  /// The path of the file, relative to the root of the repository, with `/` between the folders.
  final String path;

  /// The qualified name of the declaration, for example `App.build` or `App.new`. It is [fileName] for a file.
  final String name;

  /// The rule that the declaration does not obey.
  final StyleRule rule;

  /// The value that the check measured, for example the number of lines.
  final int value;

  /// The line of the name of the declaration, from 1.
  final int line;

  /// The name of the package of the file, for example `cadence` for `packages/cadence/lib/a.dart`.
  String get package => _packageOf(path);

  @override
  String toString() => '$path:$line: $name: ${rule.key} $value';
}

/// The values of the baseline: for each file, for each declaration, the value of each rule.
typedef StyleCounts = Map<String, Map<String, Map<String, int>>>;

/// Gives the findings of all files of `packages/*/lib` in the [root] of the repository.
List<StyleFinding> styleFindingsIn(Directory root) => [
  for (final file in _sourceFiles(root)) ...styleFindingsOf(_relative(root, file), file.readAsStringSync()),
];

/// Gives the findings of the Dart [source] of the file [path].
List<StyleFinding> styleFindingsOf(String path, String source) {
  final unit = parseString(content: source, path: path, throwIfDiagnostics: false).unit;
  final finder = _Finder(path, unit.lineInfo);
  unit.accept(finder);
  final fileLines = unit.lineInfo.lineCount - (source.endsWith('\n') ? 1 : 0);
  return [...finder.found, ...finder.fileFindings(fileLines)];
}

/// Gives the values of the [findings] of the rules that fail, as the baseline keeps them, in order.
StyleCounts countStyle(List<StyleFinding> findings) {
  final counts = <String, Map<String, Map<String, int>>>{};
  for (final finding in findings.where((each) => each.rule.fails)) {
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

/// Compares the [findings] of the rules that fail with the [baseline]. The warnings are not in the comparison.
StyleComparison compareStyle(StyleCounts baseline, List<StyleFinding> findings) {
  final added = <String>[];
  final smaller = <String>[];
  for (final finding in findings.where((each) => each.rule.fails)) {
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
///
/// For a rule that counts uses, the number is the sum of the values. For the other rules, it is the number of
/// findings.
String styleReport(List<StyleFinding> findings) {
  final report = StringBuffer('Rules that fail on a finding that is not in the baseline:\n');
  for (final rule in StyleRule.values.where((rule) => rule.fails)) {
    report.writeln('  ${_total(findings, rule)} ${rule.label}');
  }
  report.writeln('Rules that give warnings only:');
  for (final rule in StyleRule.values.where((rule) => !rule.fails)) {
    report.writeln('  ${_total(findings, rule)} ${rule.label}');
  }
  report.writeln('For each package:');
  final packages = {for (final finding in findings) finding.package}.toList()..sort();
  for (final package in packages) {
    final own = [...findings.where((each) => each.package == package)];
    report.writeln(
      '  $package: ${[for (final rule in StyleRule.values) '${rule.key} ${_total(own, rule)}'].join(', ')}',
    );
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

int _total(List<StyleFinding> findings, StyleRule rule) {
  final own = findings.where((each) => each.rule == rule);
  return rule.counts ? own.fold(0, (sum, each) => sum + each.value) : own.length;
}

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
  // The check above keeps the index in the range of the list.
  // ignore: avoid-unsafe-collection-methods
  return parts.length > 1 && parts.first == 'packages' ? parts[1] : path;
}

List<String> _staleEntries(StyleCounts baseline, StyleCounts now) => [
  for (final MapEntry(key: path, value: names) in baseline.entries)
    for (final MapEntry(key: name, value: rules) in names.entries)
      for (final rule in rules.keys)
        if (now[path]?[name]?[rule] == null) '$path: $name: $rule (the baseline has ${rules[rule] ?? 0})',
];

StyleCounts _sorted(StyleCounts counts) => {
  for (final path in counts.keys.toList()..sort())
    path: {
      for (final name in counts[path]!.keys.toList()..sort())
        name: {for (final rule in counts[path]![name]!.keys.toList()..sort()) rule: counts[path]![name]![rule]!},
    },
};

/// Gives true if the [statement] is a `return`, or a block that ends in a `return`.
bool _endsInReturn(Statement statement) => switch (statement) {
  ReturnStatement() => true,
  Block(:final statements) => statements.lastOrNull is ReturnStatement,
  _ => false,
};

/// Gives the names of the public members of a class, a mixin, an enum or an extension. Constructors are not members.
Set<String> _publicMembers(List<ClassMember> members) => {
  for (final member in members)
    ...switch (member) {
      MethodDeclaration(:final name) => [name.lexeme],
      FieldDeclaration(:final fields) => [for (final variable in fields.variables) variable.name.lexeme],
      // The analyzer can add a kind of member. A constructor and each new kind add no public name to the count.
      // ignore: avoid-wildcard-cases-with-sealed-classes
      _ => <String>[],
    },
}..removeWhere((name) => name.startsWith('_'));

/// Finds the findings of a unit, with the qualified name of each declaration.
final class _Finder extends RecursiveAstVisitor<void> {
  _Finder(this.path, this.lines);

  final String path;
  final LineInfo lines;
  final found = <StyleFinding>[];
  final _scope = <String>[];
  final _names = <String, int>{};
  final _functions = <String>[];
  final _elses = <String, ({int count, int line})>{};
  final _uses = <StyleRule, ({int count, int line})>{};

  /// Gives the findings of the full file: the `else` branches, the uses and the length of the file.
  List<StyleFinding> fileFindings(int fileLines) => [
    for (final MapEntry(key: name, value: (:count, :line)) in _elses.entries)
      StyleFinding(path, name, .elseAfterReturn, value: count, line: line),
    for (final MapEntry(key: rule, value: (:count, :line)) in _uses.entries)
      StyleFinding(path, fileName, rule, value: count, line: line),
    if (fileLines > maxFileLines) StyleFinding(path, fileName, .fileLength, value: fileLines, line: maxFileLines + 1),
  ];

  @override
  void visitClassDeclaration(ClassDeclaration node) => _type(node.namePart.typeName, node.body.members, node);

  @override
  void visitMixinDeclaration(MixinDeclaration node) => _type(node.name, node.body.members, node);

  @override
  void visitEnumDeclaration(EnumDeclaration node) => _type(node.namePart.typeName, node.body.members, node);

  @override
  void visitExtensionDeclaration(ExtensionDeclaration node) {
    final name = node.name?.lexeme ?? 'extension on ${node.onClause?.extendedType.toSource() ?? 'a type'}';
    _members(name, node.name ?? node.beginToken, node.body.members);
    _within(name, node);
  }

  @override
  void visitExtensionTypeDeclaration(ExtensionTypeDeclaration node) =>
      _type(node.namePart.typeName, node.body.members, node);

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    final name = '${node.name.lexeme}${node.isSetter ? '=' : ''}';
    final parts = (node.functionExpression.parameters, node.functionExpression.body);
    _function(_measure(name, node.name, parts), node, setter: node.isSetter ? node.name : null);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    final name = '${node.isOperator ? 'operator ' : ''}${node.name.lexeme}${node.isSetter ? '=' : ''}';
    _function(_measure(name, node.name, (node.parameters, node.body)), node, setter: node.isSetter ? node.name : null);
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    final name = node.name?.lexeme ?? 'new';
    final at = node.name ?? node.typeName?.token ?? node.beginToken;
    _function(_measure(name, at, (node.parameters, node.body)), node);
  }

  @override
  void visitFieldDeclaration(FieldDeclaration node) {
    if (!node.isStatic && !node.fields.isFinal && !node.fields.isConst) {
      for (final variable in node.fields.variables) {
        final name = [..._scope, variable.name.lexeme].join('.');
        found.add(StyleFinding(path, name, .mutableField, value: 1, line: _lineOf(variable.name)));
      }
    }
    super.visitFieldDeclaration(node);
  }

  @override
  void visitIfStatement(IfStatement node) {
    if (node.elseKeyword case final elseKeyword? when _endsInReturn(node.thenStatement)) {
      final name = _functions.lastOrNull ?? (_scope.isEmpty ? fileName : _scope.join('.'));
      final before = _elses[name];
      _elses[name] = (count: (before?.count ?? 0) + 1, line: before?.line ?? _lineOf(elseKeyword));
    }
    super.visitIfStatement(node);
  }

  @override
  void visitNamedType(NamedType node) {
    if (node.importPrefix == null && node.name.lexeme == 'dynamic') _use(.dynamic, node.name);
    super.visitNamedType(node);
  }

  @override
  void visitPostfixExpression(PostfixExpression node) {
    if (node.operator.type == .BANG) _use(.nullAssertion, node.operator);
    super.visitPostfixExpression(node);
  }

  @override
  void visitNullAssertPattern(NullAssertPattern node) {
    _use(.nullAssertion, node.operator);
    super.visitNullAssertPattern(node);
  }

  int _lineOf(Token token) => lines.getLocation(token.offset).lineNumber;

  void _use(StyleRule rule, Token at) {
    final before = _uses[rule];
    _uses[rule] = (count: (before?.count ?? 0) + 1, line: before?.line ?? _lineOf(at));
  }

  void _type(Token name, List<ClassMember> members, AstNode node) {
    _members(name.lexeme, name, members);
    _within(name.lexeme, node);
  }

  void _members(String name, Token at, List<ClassMember> members) {
    final count = _publicMembers(members).length;
    if (count <= maxPublicMembers) return;
    final qualified = [..._scope, name].join('.');
    found.add(StyleFinding(path, qualified, .publicMembers, value: count, line: _lineOf(at)));
  }

  /// Visits the function [node]. If [setter] is not `null`, the function is a setter with this name.
  void _function(String name, AstNode node, {Token? setter}) {
    final qualified = [..._scope, name].join('.');
    if (setter != null) found.add(StyleFinding(path, qualified, .setter, value: 1, line: _lineOf(setter)));
    _functions.add(qualified);
    _within(name, node);
    _functions.removeLast();
  }

  void _within(String name, AstNode node) {
    _scope.add(name);
    node.visitChildren(this);
    _scope.removeLast();
  }

  /// Adds the findings of the length and the parameters of a function. Gives the last part of its qualified name.
  String _measure(String name, Token at, (FormalParameterList?, FunctionBody) parts) {
    final (parameters, body) = parts;
    final unique = _unique([..._scope, name].join('.'), name);
    final qualified = [..._scope, unique].join('.');
    final positional = parameters?.parameters.where((each) => each.isPositional).length ?? 0;
    final bodyLines = _bodyLines(body);
    if (positional > maxPositional) {
      found.add(StyleFinding(path, qualified, .positional, value: positional, line: _lineOf(at)));
    }
    if (bodyLines > maxBodyLines) {
      found.add(StyleFinding(path, qualified, .length, value: bodyLines, line: _lineOf(at)));
    }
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
    final count = switch (body) {
      BlockFunctionBody(:final block) => _lineOf(block.rightBracket) - _lineOf(block.leftBracket) - 1,
      ExpressionFunctionBody(:final functionDefinition, :final endToken) =>
        _lineOf(endToken) - _lineOf(functionDefinition),
      // An empty body and a native body have no lines. The analyzer can also add a kind of body.
      // ignore: avoid-wildcard-cases-with-sealed-classes
      _ => 0,
    };
    return count < 0 ? 0 : count;
  }
}
