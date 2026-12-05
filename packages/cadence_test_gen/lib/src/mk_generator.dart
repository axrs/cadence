/// The generator of the test classes of an interface, from `@Mk` of `cadence_test`.
library;

import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:dart_style/dart_style.dart';

part 'interface_model.dart';

/// The source of a part file with the test classes of a library, or the errors that stop it.
final class GeneratedMk {
  const GeneratedMk._(this.source, this.errors);

  /// The source of the part file, or `null` if the library has no `@Mk` or has an error.
  final String? source;

  /// The problems of the interfaces. If there is a problem, [source] is `null`.
  final List<String> errors;
}

/// Writes the test classes of each interface of `@Mk` on the [library]. [partOf] is the file name of the library.
///
/// This function does not throw. It reports each problem of each interface in [GeneratedMk.errors].
GeneratedMk generateMk(LibraryElement library, {required String partOf}) {
  final interfaces = _interfacesOf(library);
  if (interfaces.isEmpty) return const GeneratedMk._(null, []);
  final errors = <String>[];
  final calls = <String, String>{};
  final parts = <String>[];
  for (final type in interfaces) {
    final interface = _Interface.of(type, errors);
    if (interface == null) continue;
    _addCallNames(interface, calls, errors);
    parts
      ..add(interface.writeCalls())
      ..add(interface.writeMk())
      ..add(interface.writeFake());
  }
  if (errors.isNotEmpty) return GeneratedMk._(null, errors);
  return _formatted(library, _partSource(partOf, parts));
}

/// Adds the name of the call class of each method of the [interface] to [calls], with the name of the interface.
///
/// If a different interface has a call class with the same name, adds an error to [errors].
void _addCallNames(_Interface interface, Map<String, String> calls, List<String> errors) {
  for (final method in interface.methods) {
    if (calls[method.callName] case final other?) {
      errors.add(
        '${interface.name}.${method.name}: $other also has a method `${method.name}`. Put the two interfaces in '
        'two libraries.',
      );
    }
    calls[method.callName] = interface.name;
  }
}

/// Gives the text of the part file of the library [partOf], with the [parts].
String _partSource(String partOf, List<String> parts) => [
  '// GENERATED CODE. Do not change this file. Run build_runner to write it again.',
  '',
  "part of '$partOf';",
  '',
  ...parts,
].join('\n');

/// Formats [source], the text of the part file for [library].
///
/// If the text does not parse, gives the error in [GeneratedMk.errors] and no source. This function does not throw.
GeneratedMk _formatted(LibraryElement library, String source) {
  final formatter = DartFormatter(
    languageVersion: library.languageVersion.effective,
    pageWidth: 120,
    trailingCommas: .preserve,
  );
  try {
    return GeneratedMk._(formatter.format(source), const []);
  } on FormatterException catch (error) {
    // The names come from the analyzer and from the file name. If the source still does not parse, give the error.
    return GeneratedMk._(null, ['The generated source does not parse: ${error.message()}']);
  }
}

/// Gives the interfaces of each `@Mk` on the [library], in their sequence.
List<InterfaceType> _interfacesOf(LibraryElement library) => [
  for (final annotation in library.metadata.annotations)
    if (annotation.computeConstantValue() case final value? when _isMk(value))
      for (final item in value.getField('interfaces')?.toListValue() ?? const <DartObject>[])
        if (item.toTypeValue() case final InterfaceType type) type,
];

bool _isMk(DartObject value) {
  final element = value.type?.element;
  return element?.name == 'Mk' && (element?.library?.uri.toString().startsWith('package:cadence_test/') ?? false);
}
