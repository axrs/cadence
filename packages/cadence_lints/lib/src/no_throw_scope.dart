/// Finds the classes whose code must not throw.
library;

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';

/// Gives `true` if the code of [node] is in a class that must not throw.
///
/// Such a class is a handler of cadence (a subclass of `ApiHandler`), or a class with the annotation `@noThrow`.
/// The code of a function or a closure in the class is also in the class.
bool isInNoThrowScope(AstNode node) {
  final declaration = node.thisOrAncestorOfType<ClassDeclaration>();
  final element = declaration?.declaredFragment?.element;
  return element != null && isNoThrowClass(element);
}

/// Gives `true` if [element] is a handler of cadence, or has the annotation `@noThrow`.
bool isNoThrowClass(ClassElement element) =>
    element.allSupertypes.any((type) => isCadenceElement(type.element, 'ApiHandler')) ||
    element.metadata.annotations.any(
      (annotation) => isCadenceElement(annotation.computeConstantValue()?.type?.element, 'NoThrow'),
    );

/// Gives `true` if [element] has the [name] and is in a library of the package `cadence`.
bool isCadenceElement(Element? element, String name) => _isIn(element, name, 'package:cadence/');

/// Gives `true` if [element] has the [name] and is in a library of the package `cadence_contract`.
bool isContractElement(Element? element, String name) => _isIn(element, name, 'package:cadence_contract/');

bool _isIn(Element? element, String name, String package) =>
    element != null && element.name == name && (element.library?.uri.toString().startsWith(package) ?? false);
