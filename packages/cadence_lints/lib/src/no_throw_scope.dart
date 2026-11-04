/// Finds the classes whose code must not throw.
library;

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

/// Gives `true` if the code of [node] must not throw.
///
/// The code must not throw in these places:
///
/// - A handler of cadence (a subclass of `ApiHandler`), or a class with the annotation `@noThrow`. The code of a
///   function or a closure in the class is also in the class.
/// - A function that answers a request: it has a `RequestContext` parameter, and gives a `Future<Reply>`. For
///   example, the function of `Route.handle`. The code of a closure in the function is also in the function.
bool isInNoThrowScope(AstNode node) {
  final declaration = node.thisOrAncestorOfType<ClassDeclaration>();
  final element = declaration?.declaredFragment?.element;
  if (element != null && isNoThrowClass(element)) return true;
  for (AstNode? parent = node; parent != null; parent = parent.parent) {
    final function = switch (parent) {
      FunctionExpression(declaredFragment: final ExecutableFragment fragment) ||
      MethodDeclaration(declaredFragment: final ExecutableFragment fragment) => fragment.element,
      _ => null,
    };
    if (function != null && isRequestFunction(function)) return true;
  }
  return false;
}

/// Gives `true` if [function] answers a request: it has a `RequestContext` parameter, and gives a `Future<Reply>`.
bool isRequestFunction(ExecutableElement function) {
  final result = function.returnType;
  final givesReply =
      result is InterfaceType &&
      result.isDartAsyncFuture &&
      result.typeArguments.any((argument) => isCadenceElement(argument.element, 'Reply'));
  return givesReply &&
      function.formalParameters.any((parameter) => isCadenceElement(parameter.type.element, 'RequestContext'));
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
