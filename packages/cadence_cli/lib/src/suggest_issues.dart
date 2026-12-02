/// The static analysis of `cadence check --suggest-issues`.
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:path/path.dart' as p;

/// An issue kind that the handler of an endpoint can give.
final class FoundIssue {
  /// Makes the kind [kind] with the code [code], that the code at [line] of [path] makes.
  const FoundIssue({
    required this.endpoint,
    required this.kind,
    required this.code,
    required this.path,
    required this.line,
  });

  /// The name of the endpoint.
  final String endpoint;

  /// The name of the class of the kind, for example `SkuTaken`.
  final String kind;

  /// The code of the kind, for example `shop.sku_taken`.
  final String code;

  /// The absolute path of the file that makes the kind.
  final String path;

  /// The line in [path] that makes the kind, from 1.
  final int line;

  @override
  String toString() => '$endpoint: $kind ($code) at $path:$line';
}

/// Finds the issue kinds that the handler of each endpoint can give, in the Dart files of [folders].
typedef IssueFinder = Future<Checked<List<FoundIssue>>> Function(List<String> folders);

/// Finds the issue kinds that the handler of each endpoint can give, with the analyzer.
///
/// The analysis does these steps:
///
/// 1. It finds each `Route` of `package:cadence` in [folders]. The endpoint of the route gives the name, and the
///    factory of the route gives the class of the handler.
/// 2. It reads each method of the handler. It follows each call to a function, a method, a getter or a constructor
///    that is in [folders]. A call to a method of a class also follows the same method of each subclass in [folders].
///    Thus a call to an interface of a store follows each implementation of the store.
/// 3. Each new instance of a subclass of `IssueKind` is a kind that the handler can give. The code of the kind is
///    the `code` of its static constant `info`. The analysis ignores a kind with no `info`, and `Unexpected`.
///
/// The analysis can find a kind that the handler never gives, for example on a path that does not occur. It does
/// not find a kind that comes from a package that is not in [folders]. If the analyzer fails, the result is a
/// `Fail` with `Unexpected`. This function does not throw.
Future<Checked<List<FoundIssue>>> findIssues(List<String> folders) => Checked.guardAsync(() async {
  final existing = [
    for (final folder in folders)
      if (Directory(folder).existsSync()) p.normalize(p.absolute(folder)),
  ];
  if (existing.isEmpty) return const <FoundIssue>[];
  final index = _Index();
  final collection = AnalysisContextCollection(includedPaths: existing);
  for (final context in collection.contexts) {
    final files = context.contextRoot.analyzedFiles().where((file) => file.endsWith('.dart')).toList()..sort();
    for (final file in files) {
      final result = await context.currentSession.getResolvedUnit(file);
      if (result is ResolvedUnitResult) result.unit.accept(_Indexer(index, result));
    }
  }
  return [
    for (final (endpoint, handler) in index.routes)
      for (final (kind, code, path, line) in index.kindsOf(handler))
        FoundIssue(endpoint: endpoint, kind: kind, code: code, path: path, line: line),
  ];
});

/// A piece of code that the analysis can read: the node, and the unit that has it.
typedef _Code = (AstNode, ResolvedUnitResult);

/// The declarations, the classes and the routes of the analyzed code, by a key that does not depend on the
/// context of the analyzer.
final class _Index {
  /// The body or the initializer of each function, method, constructor and variable.
  final code = <String, _Code>{};

  /// The keys of the members of each class.
  final members = <String, List<String>>{};

  /// Each method by its name, with the class and the keys of the supertypes of the class.
  final methods = <String, List<(String, Set<String>)>>{};

  /// The keys of the supertypes of each class, and the class.
  final supertypes = <String, Set<String>>{};

  /// The name of the endpoint and the key of the handler class of each route.
  final routes = <(String, String)>[];

  final _kinds = <String, List<(String, String, String, int)>>{};

  /// Gives each kind that the handler class [handler] can give: the name, the code, the path and the line.
  List<(String, String, String, int)> kindsOf(String handler) => _kinds[handler] ??= _findKinds(handler);

  /// Reads the code that the handler class [handler] can call, and gives each kind that it finds.
  ///
  /// The search starts at the members of the class and of its supertypes. Each code is read one time.
  List<(String, String, String, int)> _findKinds(String handler) {
    final found = <String, (String, String, String, int)>{};
    final seen = <String>{};
    final open = [
      for (final type in {handler, ...?supertypes[handler]}) ...?members[type],
    ];
    while (open.isNotEmpty) {
      final key = open.removeLast();
      if (!seen.add(key)) continue;
      final reader = _readerOf(key);
      if (reader == null) continue;
      for (final kind in reader.kinds) {
        found.putIfAbsent(kind.$2, () => kind);
      }
      open.addAll(reader.calls.expand(_targetsOf));
    }
    return found.values.toList();
  }

  /// Gives the reader of the code [key] after it read the code, or `null` if the index has no code for the key.
  _Reader? _readerOf(String key) {
    final found = code[key];
    if (found == null) return null;
    final (node, unit) = found;
    final reader = _Reader(unit);
    node.accept(reader);
    return reader;
  }

  /// Gives the code keys that the [call] can run: the call, and each method of the same name in a subtype.
  List<String> _targetsOf(String call) {
    final (owner, name) = _split(call);
    return [
      call,
      for (final (method, types) in methods[name] ?? const <(String, Set<String>)>[])
        if (types.contains(owner)) method,
    ];
  }
}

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

/// Gives the name of the endpoint that the [expression] gives, from its constant value.
String? _endpointName(Expression expression) {
  final element = switch (expression) {
    SimpleIdentifier(:final element) || PrefixedIdentifier(:final element) => element,
    PropertyAccess(:final propertyName) => propertyName.element,
    _ => null,
  };
  final variable = switch (element) {
    PropertyAccessorElement(:final variable) => variable,
    VariableElement() => element,
    _ => null,
  };
  return variable?.computeConstantValue()?.getField('name')?.toStringValue();
}

/// Gives the class of the handler that the factory [expression] of a route makes.
InterfaceElement? _handlerOf(Expression expression) {
  if (expression.staticType case FunctionType(returnType: final InterfaceType returned)) {
    if (_isHandler(returned.element)) return returned.element;
  }
  if (expression case FunctionExpression(body: ExpressionFunctionBody(expression: final made))) {
    if (made.staticType case final InterfaceType returned when _isHandler(returned.element)) return returned.element;
  }
  return null;
}

bool _isHandler(InterfaceElement element) =>
    element.allSupertypes.any((type) => _isIn(type.element, 'ApiHandler', 'package:cadence/'));

/// Gives `true` if [element] is a kind that an endpoint can document. `Unexpected` is not such a kind: the engine
/// gives it as `Internal`, which each endpoint documents.
bool _isKind(InterfaceElement element) =>
    !_isIn(element, 'Unexpected', 'package:cadence_contract/') &&
    element.allSupertypes.any((type) => _isIn(type.element, 'IssueKind', 'package:cadence_contract/'));

/// Gives the `code` of the static constant `info` of the [kind], or `null`.
String? _codeOf(InterfaceElement kind) {
  for (final field in kind.fields) {
    if (field.isStatic && field.name == 'info') {
      return field.computeConstantValue()?.getField('code')?.toStringValue();
    }
  }
  return null;
}

bool _isIn(Element? element, String name, String package) =>
    element != null && element.name == name && (element.library?.uri.toString().startsWith(package) ?? false);

/// Gives the key of a class: the URI of its library and its name.
String _typeKey(Element element) => '${element.library?.uri ?? 'null'}#${element.name ?? 'null'}';

/// Gives the key of a member or a function: the key of its class or extension, a dot and its name.
///
/// A getter and its variable have the same key, so a read of a variable gets to its initializer.
String _key(Element element) {
  final owner = element.enclosingElement;
  final name = element.name == null || element.name!.isEmpty ? 'new' : element.name!;
  return '${owner == null || owner is LibraryElement ? '${element.library?.uri ?? 'null'}#' : _typeKey(owner)}.$name';
}

/// Gives the key of the class and the name of the member of a [key].
(String, String) _split(String key) {
  final dot = key.lastIndexOf('.');
  return (key.substring(0, dot), key.substring(dot + 1));
}
