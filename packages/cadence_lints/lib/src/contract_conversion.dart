/// Changes a hand-written `RequestContract` into a class with the annotations of `cadence_contract_gen`.
library;

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

import 'no_throw_scope.dart';

/// One change of a text: the [text] replaces [length] characters at [offset].
final class SourceChange {
  /// Makes the change.
  const SourceChange(this.offset, this.length, this.text);

  /// The position of the first character to replace.
  final int offset;

  /// The number of characters to replace. If it is 0, the change inserts the [text].
  final int length;

  /// The new text.
  final String text;

  /// Applies each change in [changes] to [source], and gives the new text.
  static String applyAll(List<SourceChange> changes, String source) {
    final sorted = [...changes]..sort((a, b) => b.offset.compareTo(a.offset));
    var result = source;
    for (final change in sorted) {
      result = result.replaceRange(change.offset, change.offset + change.length, change.text);
    }
    return result;
  }
}

/// The annotation of each method of `RequestReader` that the conversion knows.
const _sources = {
  'path': 'Path',
  'query': 'Query',
  'queryOr': 'Query',
  'header': 'Header',
  'cookie': 'CookieParam',
  'body': 'Body',
  'bodyOr': 'Body',
};

/// Gives the changes that make the `RequestContract` [creation] an annotated class, or `null`.
///
/// The [content] is the text of the file, and [fileName] is the name of the file, for example `get_product.dart`.
/// The conversion knows this form only:
///
/// - The creation is the value of a static field of a class `C`, with the arguments `name`, `read`, and optional
///   `body` and `toRequest`. Each function is a static method of `C`.
/// - The `read` method has one parameter `r`. Each statement before the last is `final x = r.m(…)`, where `m` is
///   `path`, `query`, `queryOr`, `header`, `cookie`, `body` or `bodyOr`.
/// - The last statement is `return r.build(() => C(field: x.value, …))`. A value can also be `x.value.toSet()`.
///
/// The changes add `@IncomingRequest` to `C`, and to each field its source, its `@Rule` and its `@Default`. They make
/// the value of the field `_$CContract`, remove the `read` and the `toRequest` methods, and add the `part` file. The
/// generator writes `toRequest` in the part file.
List<SourceChange>? convertRequestContract(
  InstanceCreationExpression creation, {
  required String content,
  required String fileName,
}) {
  if (!isContractElement(creation.constructorName.element?.enclosingElement, 'RequestContract')) return null;
  final field = creation.thisOrAncestorOfType<FieldDeclaration>();
  final declaration = creation.thisOrAncestorOfType<ClassDeclaration>();
  final element = declaration?.declaredFragment?.element;
  final unit = creation.thisOrAncestorOfType<CompilationUnit>();
  if (field == null || !field.isStatic || declaration == null || element == null || unit == null) return null;
  final conversion = _Conversion(content, element, declaration);
  final found = conversion.argumentsOf(creation);
  if (found == null) return null;
  final reads = _reads(found.read, element);
  if (reads == null) return null;
  final fieldChanges = conversion.fieldChanges(reads);
  if (fieldChanges == null) return null;
  return [...fieldChanges, ...conversion.classChanges(creation, found), ?_partChange(unit, fileName)];
}

/// The arguments of a `RequestContract`: its name, the source of its body, and its `read` and `toRequest` methods.
typedef _Arguments = ({String name, String? body, MethodDeclaration read, MethodDeclaration? toRequest});

/// The read of a field: the method of the reader, its arguments, and whether the value is a set.
typedef _Read = (String, List<Expression>, bool);

/// The steps that convert one `RequestContract` of the class [declaration] in the file [content].
final class _Conversion {
  _Conversion(this.content, this.element, this.declaration);

  /// The text of the file.
  final String content;

  /// The element of the class.
  final ClassElement element;

  /// The declaration of the class.
  final ClassDeclaration declaration;

  /// The name of the class.
  String get className => declaration.namePart.typeName.lexeme;

  /// The members of the class.
  List<ClassMember> get members => declaration.body.members;

  /// Gives the arguments of the [creation], or `null` if the conversion does not know their form.
  _Arguments? argumentsOf(InstanceCreationExpression creation) {
    final found = <String, Expression>{};
    for (final argument in creation.argumentList.arguments) {
      if (argument is! NamedArgument || !_creationArguments.contains(argument.name.lexeme)) return null;
      found[argument.name.lexeme] = argument.argumentExpression;
    }
    final (name, read, toRequest, body) = (found['name'], found['read'], found['toRequest'], found['body']);
    if (name is! StringLiteral || read is! SimpleIdentifier) return null;
    if (toRequest != null && toRequest is! SimpleIdentifier) return null;
    final nameValue = name.stringValue;
    final readMethod = _staticMethod(members, read.name);
    if (nameValue == null || readMethod == null) return null;
    return (
      name: nameValue,
      body: body == null ? null : content.substring(body.offset, body.end),
      read: readMethod,
      toRequest: toRequest is SimpleIdentifier ? _staticMethod(members, toRequest.name) : null,
    );
  }

  /// Gives the change of the annotations of each field of the [reads], or `null` if a field is not in the class.
  List<SourceChange>? fieldChanges(Map<String, _Read> reads) {
    final changes = <SourceChange>[];
    for (final MapEntry(key: fieldName, value: read) in reads.entries) {
      final target = _instanceField(members, fieldName);
      if (target == null) return null;
      changes.add(_fieldChange(target, read));
    }
    return changes;
  }

  /// Gives the change that adds the source, the `@Rule` and the `@Default` of the [read] to the [target] field.
  SourceChange _fieldChange(FieldDeclaration target, _Read read) {
    final (method, arguments, toSet) = read;
    final annotation = _sources[method]!;
    final isBody = annotation == 'Body';
    final fallback = method.endsWith('Or') ? arguments.last : null;
    final offset = target.firstTokenAfterCommentAndMetadata.offset;
    final indent = _indent(offset, content);
    final lines = [
      if (isBody) '@Body()' else '@$annotation(${content.substring(arguments[0].offset, arguments[0].end)})',
      '@Rule(${_qualified(element, content, arguments[isBody ? 0 : 1], className: className)})',
      if (fallback != null)
        '@Default(${_defaultSource(element, content, fallback, className: className, toSet: toSet, field: target.fields.type?.type)})',
    ];
    return SourceChange(offset, 0, '${lines.join('\n$indent')}\n$indent');
  }

  /// Gives the changes of the class: the `@IncomingRequest`, the new value of the contract, and the removed methods.
  List<SourceChange> classChanges(InstanceCreationExpression creation, _Arguments found) {
    final arguments = ["name: '${found.name}'", if (found.body case final body?) 'body: $body'];
    return [
      SourceChange(
        declaration.firstTokenAfterCommentAndMetadata.offset,
        0,
        '@IncomingRequest(${arguments.join(', ')})\n',
      ),
      SourceChange(creation.offset, creation.length, '_\$${className}Contract'),
      _removal(members, found.read),
      if (found.toRequest case final toRequest?) _removal(members, toRequest),
    ];
  }
}

/// The named arguments of a `RequestContract` that the conversion knows.
const _creationArguments = {'name', 'body', 'read', 'toRequest'};

/// Gives the change that adds the `part` directive of the file [fileName] to the [unit], or `null` if it has it.
SourceChange? _partChange(CompilationUnit unit, String fileName) {
  final base = fileName.endsWith('.dart') ? fileName.substring(0, fileName.length - 5) : fileName;
  final part = "part '$base.g.dart';";
  if (unit.directives.any((directive) => directive is PartDirective && directive.toSource() == part)) return null;
  final last = unit.directives.lastOrNull;
  return last == null ? SourceChange(0, 0, '$part\n\n') : SourceChange(last.end, 0, '\n\n$part');
}

/// Gives each field that [read] reads: the method of the reader, its arguments, and if the value is a set.
Map<String, _Read>? _reads(MethodDeclaration read, ClassElement element) {
  final parameters = read.parameters?.parameters;
  final body = read.body;
  if (parameters == null || parameters.length != 1 || body is! BlockFunctionBody) return null;
  final reader = parameters.single.name?.lexeme;
  final statements = body.block.statements;
  if (reader == null || statements.isEmpty) return null;
  final locals = _locals(reader, statements.take(statements.length - 1));
  final made = _made(reader, statements.last, element);
  if (locals == null || made == null) return null;
  return _fieldReads(made, locals);
}

/// Gives the method of the reader and its arguments of each local of the [statements], by the name of the local.
///
/// Each statement must be `final x = r.m(…)`, where `r` is the [reader]. Else the function gives `null`.
Map<String, (String, List<Expression>)>? _locals(String reader, Iterable<Statement> statements) {
  final locals = <String, (String, List<Expression>)>{};
  for (final statement in statements) {
    if (statement is! VariableDeclarationStatement || statement.variables.variables.length != 1) return null;
    final variable = statement.variables.variables.single;
    final value = variable.initializer;
    if (value is! MethodInvocation || !_isTarget(reader, value.target)) return null;
    final method = value.methodName.name;
    final arguments = value.argumentList.arguments;
    if (!_sources.containsKey(method) || arguments.any((argument) => argument is NamedArgument)) return null;
    locals[variable.name.lexeme] = (method, [for (final argument in arguments) argument as Expression]);
  }
  return locals;
}

/// Gives the creation of the class [element] in the [last] statement `return r.build(() => C(…))`, or `null`.
InstanceCreationExpression? _made(String reader, Statement last, ClassElement element) {
  if (last is! ReturnStatement) return null;
  final build = last.expression;
  if (build is! MethodInvocation || !_isTarget(reader, build.target) || build.methodName.name != 'build') return null;
  final function = build.argumentList.arguments.singleOrNull;
  if (function is! FunctionExpression) return null;
  final functionBody = function.body;
  if (functionBody is! ExpressionFunctionBody) return null;
  final made = functionBody.expression;
  if (made is! InstanceCreationExpression || made.constructorName.element?.enclosingElement != element) return null;
  return made;
}

/// Gives the read of each field that the [made] class gets from the [locals]. Each local must go to one field.
Map<String, _Read>? _fieldReads(InstanceCreationExpression made, Map<String, (String, List<Expression>)> locals) {
  final unused = {...locals};
  final reads = <String, _Read>{};
  for (final argument in made.argumentList.arguments) {
    if (argument is! NamedArgument) return null;
    final (value, toSet) = _withoutToSet(argument.argumentExpression);
    final (method, arguments) = unused.remove(_fieldOf(value)) ?? (null, null);
    if (method == null || arguments == null) return null;
    reads[argument.name.lexeme] = (method, arguments, toSet);
  }
  return unused.isEmpty ? reads : null;
}

/// Gives the [value] without a last call of `toSet()`, and whether it had the call.
(Expression, bool) _withoutToSet(Expression value) {
  if (value is MethodInvocation && value.methodName.name == 'toSet' && value.argumentList.arguments.isEmpty) {
    return (value.target ?? value, true);
  }
  return (value, false);
}

/// The name of the local field that [value] reads: `x` for `x.value`. Else `null`.
String? _fieldOf(Expression value) => switch (value) {
  PrefixedIdentifier(:final prefix, identifier: SimpleIdentifier(name: 'value')) => prefix.name,
  PropertyAccess(target: SimpleIdentifier(:final name), propertyName: SimpleIdentifier(name: 'value')) => name,
  _ => null,
};

bool _isTarget(String reader, Expression? target) => target is SimpleIdentifier && target.name == reader;

MethodDeclaration? _staticMethod(List<ClassMember> members, String name) =>
    members.whereType<MethodDeclaration>().where((method) => method.isStatic && method.name.lexeme == name).firstOrNull;

FieldDeclaration? _instanceField(List<ClassMember> members, String name) => members
    .whereType<FieldDeclaration>()
    .where((field) => !field.isStatic && field.fields.variables.any((variable) => variable.name.lexeme == name))
    .firstOrNull;

/// Gives the change that removes [method], its comments, and the space before it. The [members] are the members of
/// its class.
SourceChange _removal(List<ClassMember> members, MethodDeclaration method) {
  final index = members.indexOf(method);
  // The check above keeps the index in the range of the list.
  // ignore: avoid-unsafe-collection-methods
  final from = index > 0 ? members[index - 1].end : method.offset;
  return SourceChange(from, method.end - from, '');
}

/// Gives the spaces before [offset] on its line.
String _indent(int offset, String content) {
  final start = content.lastIndexOf('\n', offset - 1) + 1;
  return content.substring(start, offset);
}

/// Gives the source of [expression], with the name of the class before each static member of [element].
///
/// An annotation can use a static member of its class with no prefix, but the generated part file cannot.
String _qualified(ClassElement element, String content, Expression expression, {required String className}) {
  final offsets = <int>[];
  void visit(AstNode node) {
    if (node is SimpleIdentifier && _isUnqualifiedStatic(node, element)) offsets.add(node.offset);
    for (final child in node.childEntities.whereType<AstNode>()) {
      visit(child);
    }
  }

  visit(expression);
  var text = content.substring(expression.offset, expression.end);
  for (final offset in offsets.reversed) {
    final at = offset - expression.offset;
    text = '${text.substring(0, at)}$className.${text.substring(at)}';
  }
  return text;
}

bool _isUnqualifiedStatic(SimpleIdentifier node, ClassElement element) {
  final target = node.element;
  if (target is! ExecutableElement || !target.isStatic || target.enclosingElement != element) return false;
  final parent = node.parent;
  if (parent is PrefixedIdentifier && parent.identifier == node) return false;
  if (parent is PropertyAccess && parent.propertyName == node) return false;
  if (parent is MethodInvocation && parent.methodName == node && parent.target != null) return false;
  return true;
}

/// Gives the source of the `@Default` value. An annotation is a constant, so the source has no `const`. For a set
/// field, a list literal becomes a set literal.
String _defaultSource(
  ClassElement element,
  String content,
  Expression fallback, {
  required String className,
  required bool toSet,
  DartType? field,
}) {
  if (toSet && fallback is ListLiteral) {
    final types = fallback.typeArguments;
    final items = [
      for (final item in fallback.elements) _qualified(element, content, item as Expression, className: className),
    ];
    // An empty `{}` with no type is a map. Thus an empty set gets the item type of the [field].
    final typeText = switch ((types, field)) {
      (final types?, _) => content.substring(types.offset, types.end),
      (null, InterfaceType(typeArguments: [final item])) when items.isEmpty => '<${item.getDisplayString()}>',
      _ => '',
    };
    return '$typeText{${items.join(', ')}}';
  }
  final constKeyword = switch (fallback) {
    TypedLiteral(:final constKeyword?) => constKeyword,
    InstanceCreationExpression(:final keyword?) when keyword.lexeme == 'const' => keyword,
    _ => null,
  };
  final text = _qualified(element, content, fallback, className: className);
  return constKeyword == null ? text : text.substring(constKeyword.end - fallback.offset).trimLeft();
}
