part of 'suggest_issues.dart';

/// Adds the declarations, the classes and the routes of a unit to the index.
final class _Indexer extends RecursiveAstVisitor<void> {
  _Indexer(this.index, this.unit);

  final _Index index;
  final ResolvedUnitResult unit;

  void _add(Element? element, AstNode? node, {InterfaceElement? owner}) {
    if (element == null || node == null) return;
    final key = _key(element);
    index.code[key] = (node, unit);
    if (owner != null) (index.members[_typeKey(owner)] ??= []).add(key);
  }

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    if (node.declaredFragment?.element case final element?) {
      index.supertypes[_typeKey(element)] = {for (final type in element.allSupertypes) _typeKey(type.element)};
    }
    super.visitClassDeclaration(node);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    final element = node.declaredFragment?.element;
    if (element?.enclosingElement case final InterfaceElement owner) {
      _add(element, node.body, owner: owner);
      final types = {_typeKey(owner), for (final type in owner.allSupertypes) _typeKey(type.element)};
      (index.methods[element!.name ?? ''] ??= []).add((_key(element), types));
    } else {
      _add(element, node.body);
    }
    super.visitMethodDeclaration(node);
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) {
    _add(node.declaredFragment?.element, node);
    super.visitConstructorDeclaration(node);
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    if (node.parent is CompilationUnit) _add(node.declaredFragment?.element, node.functionExpression.body);
    super.visitFunctionDeclaration(node);
  }

  @override
  void visitVariableDeclaration(VariableDeclaration node) {
    final element = node.declaredFragment?.element;
    if (element != null && element is! LocalVariableElement) _add(element, node.initializer);
    super.visitVariableDeclaration(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final type = node.constructorName.element?.enclosingElement;
    final arguments = node.argumentList.arguments.whereType<Expression>().toList();
    if (_isIn(type, 'Route', 'package:cadence/') && arguments.length >= 2) {
      // The check above keeps the index in the range of the list.
      // ignore: avoid-unsafe-collection-methods
      final endpoint = _endpointName(arguments[0]);
      // ignore: avoid-unsafe-collection-methods
      final handler = _handlerOf(arguments[1]);
      if (endpoint != null && handler != null) index.routes.add((endpoint, _typeKey(handler)));
    }
    super.visitInstanceCreationExpression(node);
  }
}

/// Collects the kinds that a piece of code makes, and the keys of the code that it calls.
final class _Reader extends RecursiveAstVisitor<void> {
  _Reader(this.unit);

  final ResolvedUnitResult unit;
  final kinds = <(String, String, String, int)>[];
  final calls = <String>{};

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final constructor = node.constructorName.element;
    if (constructor?.enclosingElement case final InterfaceElement type when _isKind(type)) {
      if (_codeOf(type) case final code?) {
        kinds.add((type.name ?? '', code, unit.path, unit.lineInfo.getLocation(node.offset).lineNumber));
      }
    } else if (constructor != null) {
      calls.add(_key(constructor));
    }
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.element case final ExecutableElement element) calls.add(_key(element));
    super.visitSimpleIdentifier(node);
  }
}
