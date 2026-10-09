/// The rule `prefer_checked_store`.
library;

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/error/error.dart';

import 'no_throw_scope.dart';

/// Finds a public method of a store that gives a `Future<T>`, and not a `Future<Checked<T>>`.
///
/// A store is a class whose name ends with `Store`. A store gives a failure as a `Fail`, so a handler cannot forget
/// it. The rule does not examine:
///
/// - a method with `@override`, because its type comes from the supertype,
/// - a static method, a getter, a setter or an operator,
/// - a method that does not give a `Future` or a `FutureOr`.
final class PreferCheckedStore extends AnalysisRule {
  /// Makes the rule.
  PreferCheckedStore()
    : super(name: code.lowerCaseName, description: 'A public method of a store gives a Future<Checked<T>>.');

  /// The code of the rule.
  static const code = LintCode(
    'prefer_checked_store',
    'The public method of a store gives a Future<Checked<T>>, not a Future<T>.',
    correctionMessage: 'Change the type to Future<Checked<T>>. Use Checked.guardAsync for code that can throw.',
    severity: DiagnosticSeverity.WARNING,
  );

  @override
  DiagnosticCode get diagnosticCode => code;

  /// Gives the name of each method in [unit] that this rule finds.
  static List<Token> find(CompilationUnit unit) => [
    for (final declaration in unit.declarations.whereType<ClassDeclaration>())
      if (declaration.namePart.typeName.lexeme.endsWith('Store'))
        for (final method in declaration.body.members.whereType<MethodDeclaration>())
          if (_isNotChecked(method)) method.name,
  ];

  static bool _isNotChecked(MethodDeclaration method) {
    final element = method.declaredFragment?.element;
    if (element == null || method.isStatic || method.isGetter || method.isSetter || method.isOperator) return false;
    if (!element.isPublic || element.metadata.hasOverride) return false;
    final type = element.returnType;
    if (type is! InterfaceType || !(type.isDartAsyncFuture || type.isDartAsyncFutureOr)) return false;
    final value = type.typeArguments.single;
    return !(value is InterfaceType &&
        [value, ...value.allSupertypes].any((type) => isContractElement(type.element, 'Checked')));
  }

  @override
  void registerNodeProcessors(RuleVisitorRegistry registry, RuleContext context) {
    registry.addCompilationUnit(this, _Reporter(this));
  }
}

final class _Reporter extends SimpleAstVisitor<void> {
  _Reporter(this.rule);

  final PreferCheckedStore rule;

  @override
  void visitCompilationUnit(CompilationUnit node) {
    for (final name in PreferCheckedStore.find(node)) {
      rule.reportAtToken(name);
    }
  }
}
