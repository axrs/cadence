/// The rule `rules_must_be_const`.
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

/// Finds a rule that is not `const`. A rule is a `Schema` of `cadence_contract`.
///
/// An annotation such as `@Rule(ProductRules.name)` accepts only a constant. A hand-written contract and a generated
/// contract can thus share a rule only if the rule is `const`. The rule finds:
///
/// - a generative constructor of a subclass of `Schema` that is not `const`,
/// - a subclass of `Schema` with no constructor, because the default constructor is not `const`,
/// - a top-level variable or a static field of a `Schema` type that is not `const`.
final class RulesMustBeConst extends AnalysisRule {
  /// Makes the rule.
  RulesMustBeConst() : super(name: code.lowerCaseName, description: 'A rule (a Schema) is const.');

  /// The code of the rule.
  static const code = LintCode(
    'rules_must_be_const',
    'A rule must be const, so that an annotation can use it.',
    correctionMessage: 'Make the constructor const, or declare the variable with const.',
    severity: DiagnosticSeverity.ERROR,
  );

  @override
  DiagnosticCode get diagnosticCode => code;

  /// Gives the token of each declaration in [unit] that this rule finds.
  static List<Token> find(CompilationUnit unit) => [
    for (final declaration in unit.declarations) ..._findIn(declaration),
  ];

  static Iterable<Token> _findIn(CompilationUnitMember declaration) sync* {
    switch (declaration) {
      case ClassDeclaration():
        final element = declaration.declaredFragment?.element;
        if (element != null && _isSchema(element.thisType)) {
          final constructors = declaration.body.members.whereType<ConstructorDeclaration>().toList();
          if (constructors.isEmpty) yield declaration.namePart.typeName;
          for (final constructor in constructors) {
            if (constructor.factoryKeyword == null && constructor.constKeyword == null) {
              yield constructor.firstTokenAfterCommentAndMetadata;
            }
          }
        }
        for (final field in declaration.body.members.whereType<FieldDeclaration>()) {
          if (field.isStatic) yield* _variables(field.fields);
        }
      case TopLevelVariableDeclaration():
        yield* _variables(declaration.variables);
      default:
        break;
    }
  }

  static Iterable<Token> _variables(VariableDeclarationList list) sync* {
    if (list.isConst) return;
    for (final variable in list.variables) {
      final type = variable.declaredFragment?.element.type;
      if (type != null && _isSchema(type)) yield variable.name;
    }
  }

  static bool _isSchema(DartType type) =>
      type is InterfaceType &&
      [type, ...type.allSupertypes].any((supertype) => isContractElement(supertype.element, 'Schema'));

  @override
  void registerNodeProcessors(RuleVisitorRegistry registry, RuleContext context) {
    registry.addCompilationUnit(this, _Reporter(this));
  }
}

final class _Reporter extends SimpleAstVisitor<void> {
  _Reporter(this.rule);

  final RulesMustBeConst rule;

  @override
  void visitCompilationUnit(CompilationUnit node) {
    for (final token in RulesMustBeConst.find(node)) {
      rule.reportAtToken(token);
    }
  }
}
