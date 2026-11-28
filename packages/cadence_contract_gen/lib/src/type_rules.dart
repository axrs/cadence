/// The rules and the Data that the generator finds from the Dart type of a field.
library;

import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';

import 'dart_literal.dart';

/// Finds the rule of a Dart type, and the expression that makes the Data of a value of the type.
///
/// | Dart type | Rule |
/// |---|---|
/// | `String`, `int`, `double`, `num`, `bool` | `TextRule`, `Integer`, `Number`, `Number`, `Flag` |
/// | `DateTime`, `Uint8List` | `Timestamp`, `Bytes` |
/// | an `enum` | `Choice`, with the `@WireName` of each value |
/// | `List<T>`, `Set<T>` | `Many`. A `Set` has `unique: true`. Only a field can be a `Set` |
/// | `Map<String, V>` | `MapOf` |
/// | a class with a contract annotation | the `schema` of its `contract` |
final class TypeRules {
  /// Makes the rules. The [wireNameOf] function gives the `@WireName` of an enum value, or `null`.
  ///
  /// The [isContract] function tells if a class has a contract annotation. The rule of such a class is the schema of
  /// its `static const contract`.
  TypeRules(this.wireNameOf, this.isContract);

  /// Gives `true` if the class has a contract annotation, so the class has a `contract`.
  final bool Function(ClassElement type) isContract;

  /// Gives the text of the `@WireName` of an enum value, or `null`.
  final String? Function(FieldElement value) wireNameOf;

  /// The source of each function of wire names, by the name of the function.
  final Map<String, String> wireFunctions = {};

  /// Gives the source of the rule of [type], or `null` if the type has no rule.
  ///
  /// If [csv] is `true`, a list rule reads the items of one text with a comma between them.
  String? ruleOf(DartType type, {bool csv = false}) {
    if (type is! InterfaceType || type.nullabilitySuffix == .question) return null;
    final element = type.element;
    if (element is EnumElement) {
      final wire = _wireFunction(element);
      return wire == null
          ? 'Choice(${element.displayName}.values)'
          : 'Choice(${element.displayName}.values, wire: $wire)';
    }
    if (element is ClassElement && isContract(element)) return '${element.displayName}.contract.schema';
    final core = element.library.isDartCore;
    final collection = switch (element.name) {
      'List' || 'Set' when core => element.name,
      _ => null,
    };
    if (collection != null) {
      final item = ruleOf(type.typeArguments.single);
      if (item == null) return null;
      return 'Many($item${collection == 'Set' ? ', unique: true' : ''}${csv ? ', csv: true' : ''})';
    }
    if (core && element.name == 'Map' && type.typeArguments.first.isDartCoreString) {
      final value = ruleOf(type.typeArguments.last);
      return value == null ? null : 'MapOf($value)';
    }
    return switch ((element.name, core)) {
      ('String', true) => 'TextRule()',
      ('int', true) => 'Integer()',
      ('double' || 'num', true) => 'Number()',
      ('bool', true) => 'Flag()',
      ('DateTime', true) => 'Timestamp()',
      ('Uint8List', false) when element.library.uri.toString() == 'dart:typed_data' => 'Bytes()',
      _ => null,
    };
  }

  /// Gives `true` if [type] is a `Set`. The rule of a set gives a list, so the reader makes the set.
  static bool isSet(DartType type) => type is InterfaceType && type.isDartCoreSet;

  /// Gives `true` if a type argument of [type], at each level, is a `Set`.
  ///
  /// The reader makes a set only of the field itself. Thus a set inside a list or a map stays a list.
  static bool hasNestedSet(DartType type) =>
      type is InterfaceType && type.typeArguments.any((argument) => isSet(argument) || hasNestedSet(argument));

  /// Gives the expression that makes the Data of the [value] of the type [type], or `null` if there is none.
  ///
  /// The [depth] makes the names of the parameters in nested functions different.
  String? dataOf(DartType type, String value, {int depth = 0}) {
    if (type is! InterfaceType || type.nullabilitySuffix == .question) return null;
    final element = type.element;
    if (element is EnumElement) {
      final wire = _wireFunction(element);
      return wire == null ? '$value.name' : '$wire($value)';
    }
    if (element is ClassElement && isContract(element)) return '${element.displayName}.contract.toData($value)';
    final item = depth == 0 ? 'item' : 'item$depth';
    if (type.isDartCoreList || type.isDartCoreSet) {
      final data = dataOf(type.typeArguments.single, item, depth: depth + 1);
      if (data == null) return null;
      if (data == item) return type.isDartCoreSet ? '$value.toList()' : value;
      return '$value.map(($item) => $data).toList()';
    }
    if (type.isDartCoreMap && type.typeArguments.first.isDartCoreString) {
      final data = dataOf(type.typeArguments.last, item, depth: depth + 1);
      if (data == null) return null;
      return data == item ? value : '$value.map((key, $item) => MapEntry(key, $data))';
    }
    if (type.isDartCoreString || type.isDartCoreInt || type.isDartCoreDouble || type.isDartCoreNum) return value;
    if (type.isDartCoreBool) return value;
    if (element.library.isDartCore && element.name == 'DateTime') return 'DataTimestamp($value)';
    if (element.name == 'Uint8List' && element.library.uri.toString() == 'dart:typed_data') return 'DataBytes($value)';
    return null;
  }

  /// Gives the name of the function of the wire names of [element], or `null` if no value has a `@WireName`.
  String? _wireFunction(EnumElement element) {
    final values = [
      for (final value in element.constants) (value.name ?? '', wireNameOf(value)),
    ];
    if (values.every((value) => value.$2 == null)) return null;
    final enumName = element.name ?? '';
    final name = '_\$${enumName}WireName';
    wireFunctions[name] ??= [
      '/// Gives the wire name of a value of [$enumName].',
      'String $name($enumName value) => switch (value) {',
      for (final (value, wire) in values) '  $enumName.$value => ${dartLiteral(wire ?? value)},',
      '};',
      '',
    ].join('\n');
    return name;
  }
}
