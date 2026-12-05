/// Writes the contracts of the annotated classes of a library.
library;

import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:analyzer/dart/element/type_system.dart';

import 'dart_literal.dart';
import 'generated_file.dart';
import 'type_rules.dart';

part 'contract_templates.dart';
part 'generator_annotations.dart';
part 'class_writer.dart';
part 'contract_shapes.dart';
part 'field_reads.dart';
part 'union_writer.dart';

/// The result of the generator for one library.
final class GeneratedContracts {
  const GeneratedContracts._(this.source, this.errors);

  /// The formatted source of the part file, or `null` if there is no source.
  ///
  /// The source is `null` if the library has no annotated class, or if [errors] is not empty.
  final String? source;

  /// Each problem in the annotated classes. The generator writes no source if there is a problem.
  final List<String> errors;
}

/// Writes the part file with the contracts of the annotated classes in [library].
///
/// The part file is a part of the file [partOf], for example `outgoing_product.dart`. This function collects each
/// problem in each class, and does not throw.
GeneratedContracts generateContracts(LibraryElement library, {required String partOf}) {
  final errors = <String>[];
  final rules = _typeRules();
  // The class writers add the wire functions to the rules. Thus write the classes first.
  final parts = [..._classParts(rules, errors, library), ...rules.wireFunctions.values];
  if (errors.isNotEmpty || parts.isEmpty) return GeneratedContracts._(null, errors);
  final formatted = formatGenerated(_contractSource(partOf, _withKeep(parts)), library);
  return GeneratedContracts._(formatted.text, [...errors, ?formatted.error]);
}

/// Gives the rules of the types of the fields: the wire name of a field, and the kinds of class with a schema.
TypeRules _typeRules() => TypeRules(
  (value) => _annotationsOf(value)['WireName']?.$1.getField('name')?.toStringValue(),
  (type) => switch (_kindOf(type)) {
    .incomingBody || .outgoing || .row || .union => true,
    .incomingRequest || .variant || .issue || null => false,
  },
);

/// Gives the source of each class of the [library] with a kind. Adds each problem to [errors].
///
/// A variant has no source of its own: the union writes the functions of each variant.
List<String> _classParts(TypeRules rules, List<String> errors, LibraryElement library) => [
  for (final type in library.classes)
    if (_kindOf(type) case final kind? when kind != .variant)
      ?_ClassWriter(library.typeSystem, rules, errors, type: type, kind: kind).write(),
];

/// Gives the [parts], with the value [_keep] if a part uses it.
List<String> _withKeep(List<String> parts) => [
  ...parts,
  if (parts.any((part) => part.contains(_keep)))
    '/// The default value of a nullable parameter of `copyWith`: keep the value of the field.\n'
        'const Object $_keep = Object();\n',
];

/// Gives the source of the part file of [partOf] with the [parts].
String _contractSource(String partOf, List<String> parts) => [
  generatedHeader,
  '// A class that does not use its members mixin leaves the mixin unused.',
  '// ignore_for_file: unused_element',
  '',
  "part of '$partOf';",
  '',
  ...parts,
].join('\n');

/// The name of the value that tells `copyWith` to keep a nullable field.
const _keep = r'_$keep';

/// The name of the getter of a members mixin that gives the value as its class.
const _value = r'_$value';

/// Puts the value of each placeholder `{{name}}` of the [text] in it, from the [values].
///
/// The function reads the text one time. Thus it does not fill a placeholder in a value again.
String _fill(String text, Map<String, String> values) =>
    text.replaceAllMapped(RegExp(r'\{\{(\w+)\}\}'), (match) => values[match[1]]!);
