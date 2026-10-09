/// The rule `unsafe_methods_declare_idempotency`.
library;

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';

import 'no_throw_scope.dart';

/// Finds a `POST` or a `PATCH` endpoint that does not declare its idempotency.
///
/// `App.build` fails for such an endpoint when `IdempotencyPolicy.requireDeclaration` is on. This rule shows the
/// same problem in the IDE. The rule examines each `Endpoint` of `cadence_contract`:
///
/// - The method comes from `Endpoint.post` or `Endpoint.patch`, or from the `method` argument of `Endpoint`.
/// - If the `idempotency` argument is not there, the value is `Idempotency.none`.
///
/// The rule does not examine an argument that is not a constant.
final class UnsafeMethodsDeclareIdempotency extends AnalysisRule {
  /// Makes the rule.
  UnsafeMethodsDeclareIdempotency()
    : super(name: code.lowerCaseName, description: 'A POST or a PATCH endpoint declares its idempotency.');

  /// The code of the rule.
  static const code = LintCode(
    'unsafe_methods_declare_idempotency',
    'A POST or a PATCH endpoint must declare its idempotency. App.build fails for this endpoint.',
    correctionMessage: 'Give Idempotency.required, Idempotency.optional, or Idempotency.notApplicable with a reason.',
    severity: DiagnosticSeverity.ERROR,
  );

  @override
  DiagnosticCode get diagnosticCode => code;

  /// Gives each node in [unit] that this rule finds: the `idempotency` argument, or else the constructor name.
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

  final UnsafeMethodsDeclareIdempotency rule;

  @override
  void visitCompilationUnit(CompilationUnit node) {
    UnsafeMethodsDeclareIdempotency.find(node).forEach(rule.reportAtNode);
  }
}

final class _Finder extends RecursiveAstVisitor<void> {
  final List<AstNode> found = [];

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final constructor = node.constructorName.element;
    if (constructor != null && isContractElement(constructor.enclosingElement, 'Endpoint') && _isUnsafe(node)) {
      final idempotency = _argument(node, 'idempotency');
      if (idempotency == null) {
        found.add(node.constructorName);
      } else if (_isNone(idempotency)) {
        found.add(idempotency);
      }
    }
    super.visitInstanceCreationExpression(node);
  }

  static bool _isUnsafe(InstanceCreationExpression node) {
    final name = node.constructorName.name?.name;
    if (name == 'post' || name == 'patch') return true;
    if (name != null && name != 'new') return false;
    final method = _argument(node, 'method')?.computeConstantValue()?.value?.toStringValue();
    return method == 'POST' || method == 'PATCH';
  }

  static bool _isNone(Expression idempotency) {
    final mode = idempotency.computeConstantValue()?.value?.getField('mode');
    if (mode == null) return false;
    return (mode.variable?.name ?? mode.getField('_name')?.toStringValue()) == 'none';
  }

  static Expression? _argument(InstanceCreationExpression node, String name) {
    for (final argument in node.argumentList.arguments) {
      if (argument is NamedArgument && argument.name.lexeme == name) return argument.argumentExpression;
    }
    return null;
  }
}
