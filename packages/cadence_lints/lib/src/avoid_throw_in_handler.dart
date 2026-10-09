/// The rule `avoid_throw_in_handler`.
library;

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';

import 'no_throw_scope.dart';

/// Finds a `throw` or a `rethrow` in a handler, or in a class with `@noThrow`.
///
/// A handler gives a failure as a value: a `Reject`, a `Reply.fail` or a `Checked`. The safety net of the engine
/// changes an exception into a `500` response.
final class AvoidThrowInHandler extends AnalysisRule {
  /// Makes the rule.
  AvoidThrowInHandler()
    : super(name: code.lowerCaseName, description: 'Do not throw in a handler, or in a class with @noThrow.');

  /// The code of the rule.
  static const code = LintCode(
    'avoid_throw_in_handler',
    'Do not throw in a handler, or in a class with @noThrow.',
    correctionMessage: 'Give the failure as a value: a Reject, a Reply.fail or a Checked.',
    severity: DiagnosticSeverity.WARNING,
  );

  @override
  DiagnosticCode get diagnosticCode => code;

  /// Gives each `throw` and each `rethrow` in [unit] that this rule finds.
  static List<Expression> find(CompilationUnit unit) {
    final finder = _Finder();
    unit.accept(finder);
    return finder.found;
  }

  @override
  void registerNodeProcessors(RuleVisitorRegistry registry, RuleContext context) {
    registry.addCompilationUnit(this, _Reporter(this));
  }
}

final class _Reporter extends SimpleAstVisitor<void> {
  _Reporter(this.rule);

  final AvoidThrowInHandler rule;

  @override
  void visitCompilationUnit(CompilationUnit node) {
    AvoidThrowInHandler.find(node).forEach(rule.reportAtNode);
  }
}

final class _Finder extends RecursiveAstVisitor<void> {
  final List<Expression> found = [];

  @override
  void visitThrowExpression(ThrowExpression node) {
    if (isInNoThrowScope(node)) found.add(node);
    super.visitThrowExpression(node);
  }

  @override
  void visitRethrowExpression(RethrowExpression node) {
    if (isInNoThrowScope(node)) found.add(node);
    super.visitRethrowExpression(node);
  }
}
