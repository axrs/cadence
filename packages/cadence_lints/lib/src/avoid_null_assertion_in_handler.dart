/// The rule `avoid_null_assertion_in_handler`.
library;

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';

import 'no_throw_scope.dart';

/// Finds a `!` on a nullable value in a handler, or in a class with `@noThrow`.
///
/// The rule finds the `!` of an expression and the `!` of a pattern. If the value is `null`, the `!` throws.
final class AvoidNullAssertionInHandler extends AnalysisRule {
  /// Makes the rule.
  AvoidNullAssertionInHandler()
    : super(
        name: code.lowerCaseName,
        description: 'Do not use ! on a nullable value in a handler, or in a class with @noThrow.',
      );

  /// The code of the rule.
  static const code = LintCode(
    'avoid_null_assertion_in_handler',
    'Do not use ! on a nullable value in a handler, or in a class with @noThrow. The ! throws if the value is null.',
    correctionMessage: 'Examine the value for null, and give a failure as a value.',
    severity: DiagnosticSeverity.WARNING,
  );

  @override
  DiagnosticCode get diagnosticCode => code;

  /// Gives each `!` expression and each `!` pattern in [unit] that this rule finds.
  static List<AstNode> find(CompilationUnit unit) {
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

  final AvoidNullAssertionInHandler rule;

  @override
  void visitCompilationUnit(CompilationUnit node) {
    AvoidNullAssertionInHandler.find(node).forEach(rule.reportAtNode);
  }
}

final class _Finder extends RecursiveAstVisitor<void> {
  final List<AstNode> found = [];

  @override
  void visitPostfixExpression(PostfixExpression node) {
    if (node.operator.type == TokenType.BANG && isInNoThrowScope(node)) found.add(node);
    super.visitPostfixExpression(node);
  }

  @override
  void visitNullAssertPattern(NullAssertPattern node) {
    if (isInNoThrowScope(node)) found.add(node);
    super.visitNullAssertPattern(node);
  }
}
