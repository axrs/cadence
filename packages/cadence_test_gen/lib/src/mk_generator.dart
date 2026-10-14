/// The generator of the test classes of an interface, from `@Mk` of `cadence_test`.
library;

import 'package:analyzer/dart/constant/value.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/dart/element/type.dart';
import 'package:dart_style/dart_style.dart';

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
    for (final method in interface.methods) {
      if (calls[method.callName] case final other?) {
        errors.add(
          '${interface.name}.${method.name}: $other also has a method `${method.name}`. Put the two interfaces in '
          'two libraries.',
        );
      }
      calls[method.callName] = interface.name;
    }
    parts.add(interface.writeCalls());
  }
  if (errors.isNotEmpty) return GeneratedMk._(null, errors);
  final source = [
    '// GENERATED CODE. Do not change this file. Run build_runner to write it again.',
    '',
    "part of '$partOf';",
    '',
    ...parts,
  ].join('\n');
  final formatter = DartFormatter(
    languageVersion: library.languageVersion.effective,
    pageWidth: 120,
    trailingCommas: TrailingCommas.preserve,
  );
  return GeneratedMk._(formatter.format(source), errors);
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

/// An interface and the methods that the generator writes calls for.
final class _Interface {
  _Interface(this.name, this.methods);

  /// Reads the methods of [type], with the methods of its supertypes. If [type] has a problem, adds it to [errors]
  /// and gives `null`.
  static _Interface? of(InterfaceType type, List<String> errors) {
    final name = type.element.name ?? '';
    final problems = <String>[];
    if (type.element.typeParameters.isNotEmpty) problems.add('$name: a generic interface is not supported.');
    final methods = <String, _Method>{};
    for (final candidate in [type, ...type.allSupertypes]) {
      if (candidate.isDartCoreObject) continue;
      for (final getter in candidate.getters) {
        if (!getter.isStatic) {
          problems.add('$name.${getter.name}: a getter is not supported. Use a method.');
        }
      }
      for (final setter in candidate.setters) {
        if (!setter.isStatic) {
          problems.add('$name.${setter.name}: a setter is not supported. Use a method.');
        }
      }
      for (final method in candidate.methods) {
        final methodName = method.name ?? '';
        if (method.isStatic || methodName.startsWith('_') || methods.containsKey(methodName)) continue;
        if (method.typeParameters.isNotEmpty) {
          problems.add('$name.$methodName: a generic method is not supported.');
          continue;
        }
        if (!method.returnType.isDartAsyncFuture) {
          problems.add('$name.$methodName: the method must give a `Future`.');
          continue;
        }
        methods[methodName] = _Method(method);
      }
    }
    if (problems.isNotEmpty) {
      errors.addAll(problems);
      return null;
    }
    return _Interface(name, [for (final method in methods.values) method]);
  }

  final String name;
  final List<_Method> methods;

  /// The sealed class of the calls and a call class for each method.
  String writeCalls() {
    final out = StringBuffer()
      ..writeln('/// A call to a [$name].')
      ..writeln('sealed class ${name}Call {}')
      ..writeln();
    for (final method in methods) {
      out
        ..writeln(method.writeCall(name))
        ..writeln();
    }
    return out.toString();
  }
}

/// A method of an interface.
final class _Method {
  _Method(this.element);

  final MethodElement element;

  String get name => element.name ?? '';

  /// The name of the call class: `findById` gives `FindByIdCall`.
  String get callName => '${name[0].toUpperCase()}${name.substring(1)}Call';

  List<FormalParameterElement> get parameters => element.formalParameters;

  /// The call class, with one field for each parameter.
  String writeCall(String interface) {
    final positional = [
      for (final parameter in parameters)
        if (parameter.isPositional) 'this.${parameter.name}',
    ];
    final named = [
      for (final parameter in parameters)
        if (parameter.isNamed) 'required this.${parameter.name}',
    ];
    final arguments = [...positional, if (named.isNotEmpty) '{${named.join(', ')}}'].join(', ');
    final fields = [
      for (final parameter in parameters)
        '  /// The argument `${parameter.name}`.\n  final ${parameter.type.getDisplayString()} ${parameter.name};\n',
    ];
    final text = [for (final parameter in parameters) '${parameter.name}: \$${parameter.name}'].join(', ');
    return [
      '/// A call of [$interface.$name].',
      'final class $callName extends ${interface}Call {',
      '  /// Makes the call with the arguments of the method.',
      '  $callName($arguments);',
      '',
      ...fields,
      '  @override',
      "  String toString() => '$callName($text)';",
      '}',
    ].join('\n');
  }
}
