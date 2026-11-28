/// The rule `unsafe_methods_declare_idempotency`.
library;

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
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
    severity: .ERROR,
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
    _check(
      node.constructorName.element,
      node.argumentList,
      name: node.constructorName.name?.name,
      creation: node.constructorName,
    );
    super.visitInstanceCreationExpression(node);
  }

  // A dot shorthand, for example `.post(…)` or `.new(…)`, is not an `InstanceCreationExpression`.
  @override
  void visitDotShorthandConstructorInvocation(DotShorthandConstructorInvocation node) {
    _check(node.element, node.argumentList, name: node.constructorName.name, creation: node.constructorName);
    super.visitDotShorthandConstructorInvocation(node);
  }

  /// Checks a call of the [constructor] with the [name] and the [arguments]. If the call has a problem, adds
  /// [creation] or the argument `idempotency` to [found].
  void _check(
    ConstructorElement? constructor,
    ArgumentList arguments, {
    required String? name,
    required AstNode creation,
  }) {
    if (constructor == null || !isContractElement(constructor.enclosingElement, 'Endpoint')) return;
    if (!_isUnsafe(name, arguments)) return;
    final idempotency = _argument(arguments, 'idempotency');
    if (idempotency == null) {
      found.add(creation);
    } else if (_isNone(idempotency)) {
      found.add(idempotency);
    }
  }

  static bool _isUnsafe(String? name, ArgumentList arguments) {
    if (name == 'post' || name == 'patch') return true;
    if (name != null && name != 'new') return false;
    final method = _argument(arguments, 'method')?.computeConstantValue()?.value?.toStringValue();
    return method == 'POST' || method == 'PATCH';
  }

  static bool _isNone(Expression idempotency) {
    final mode = idempotency.computeConstantValue()?.value?.getField('mode');
    if (mode == null) return false;
    return (mode.variable?.name ?? mode.getField('_name')?.toStringValue()) == 'none';
  }

  static Expression? _argument(ArgumentList arguments, String name) {
    for (final argument in arguments.arguments) {
      if (argument is NamedArgument && argument.name.lexeme == name) return argument.argumentExpression;
    }
    return null;
  }
}
