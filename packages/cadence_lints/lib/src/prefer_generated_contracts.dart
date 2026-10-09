/// The rule `prefer_generated_contracts`.
library;

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/error/error.dart';

import 'no_throw_scope.dart';

/// Finds a contract that a person wrote by hand: a `Contract`, a `RequestContract`, or an `ObjectRule` that is not in
/// a contract.
///
/// The generator of `cadence_contract_gen` writes the same contract from an annotated class. A hand-written
/// contract is also correct, so the severity is info. The rule does not examine a generated file (`.g.dart`) or a
/// package of cadence. The quick fix `ConvertToAnnotations` changes a `RequestContract` into an annotated class.
final class PreferGeneratedContracts extends AnalysisRule {
  /// Makes the rule.
  PreferGeneratedContracts()
    : super(name: code.lowerCaseName, description: 'Prefer an annotated class to a hand-written contract.');

  /// The code of the rule.
  static const code = LintCode(
    'prefer_generated_contracts',
    'This contract is hand-written. The generator can write it from an annotated class.',
    correctionMessage: 'Annotate the class, for example with @IncomingRequest, and run build_runner.',
  );

  @override
  DiagnosticCode get diagnosticCode => code;

  /// Gives the constructor name of each hand-written contract in [unit].
  static List<ConstructorName> find(CompilationUnit unit) {
    final source = unit.declaredFragment?.source;
    if (source == null || source.fullName.endsWith('.g.dart')) return const [];
    final package = source.uri.pathSegments.firstOrNull ?? '';
    if (source.uri.isScheme('package') && (package == 'cadence' || package.startsWith('cadence_'))) return const [];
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

  final PreferGeneratedContracts rule;

  @override
  void visitCompilationUnit(CompilationUnit node) {
    PreferGeneratedContracts.find(node).forEach(rule.reportAtNode);
  }
}

final class _Finder extends RecursiveAstVisitor<void> {
  final List<ConstructorName> found = [];

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final type = node.constructorName.element?.enclosingElement;
    if (isContractElement(type, 'Contract') || isContractElement(type, 'RequestContract')) {
      found.add(node.constructorName);
    } else if (isContractElement(type, 'ObjectRule') && !_isInContract(node)) {
      found.add(node.constructorName);
    }
    super.visitInstanceCreationExpression(node);
  }

  static bool _isInContract(AstNode node) {
    for (var parent = node.parent; parent != null; parent = parent.parent) {
      if (parent is InstanceCreationExpression) {
        final type = parent.constructorName.element?.enclosingElement;
        if (isContractElement(type, 'Contract') || isContractElement(type, 'RequestContract')) return true;
      }
    }
    return false;
  }
}
