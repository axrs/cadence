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

/// An interface and the methods that the generator writes calls for.
final class _Interface {
  _Interface(this.name, this.methods);

  /// Reads the methods of [type], with the methods of its supertypes. If [type] has a problem, adds it to [errors]
  /// and gives `null`.
  static _Interface? of(InterfaceType type, List<String> errors) {
    final name = type.element.name ?? '';
    final problems = [if (type.element.typeParameters.isNotEmpty) '$name: a generic interface is not supported.'];
    final methods = <String, _Method>{};
    for (final candidate in [type, ...type.allSupertypes].where((candidate) => !candidate.isDartCoreObject)) {
      problems.addAll(_accessorProblems(name, candidate));
      for (final method in candidate.methods) {
        final methodName = method.name ?? '';
        if (method.isStatic || methodName.startsWith('_') || methods.containsKey(methodName)) continue;
        if (_methodProblem(name, method) case final problem?) {
          problems.add(problem);
        } else {
          methods[methodName] = _Method(method);
        }
      }
    }
    // With no method, the test classes have nothing to answer, and the source does not compile.
    if (methods.isEmpty && problems.isEmpty) problems.add('$name: the interface has no method that gives a `Future`.');
    if (problems.isEmpty) return _Interface(name, [...methods.values]);
    errors.addAll(problems);
    return null;
  }

  /// Gives a problem for each getter and each setter of the [candidate] that is not static.
  static List<String> _accessorProblems(String name, InterfaceType candidate) => [
    for (final getter in candidate.getters)
      if (!getter.isStatic) '$name.${getter.name ?? ''}: a getter is not supported. Use a method.',
    for (final setter in candidate.setters)
      if (!setter.isStatic) '$name.${setter.name ?? ''}: a setter is not supported. Use a method.',
  ];

  /// Gives the problem of the [method] of the interface [name], or `null` if the generator can write it.
  static String? _methodProblem(String name, MethodElement method) {
    final methodName = method.name ?? '';
    if (method.typeParameters.isNotEmpty) return '$name.$methodName: a generic method is not supported.';
    if (!method.returnType.isDartAsyncFuture) return '$name.$methodName: the method must give a `Future`.';
    if (_reserved.contains(methodName)) {
      return '$name.$methodName: the name is a member of the test classes. Use a different name.';
    }
    return null;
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

  /// The recording mock: one `MkQueue` for each answer type.
  String writeMk() {
    final queues = _queues();
    final out = StringBuffer()
      ..writeln('/// A [$name] that gives the answers of its queues, and records each call.')
      ..writeln('final class Mk$name implements $name {');
    for (final MapEntry(key: answer, value: queue) in queues.entries) {
      _writeQueue(out, queues.length == 1 ? name : '$name.$queue', (answer: answer, queue: queue));
    }
    _writeTotals(out, queues.values);
    for (final method in methods) {
      out
        ..writeln('  @override')
        ..writeln(
          '  Future<${method.answer.text}> ${method.name}(${method.signature}) => '
          '${method.member(queues[method.answer.text] ?? 'mk')}.reply(${method.newCall});',
        )
        ..writeln();
    }
    out.writeln('}');
    return out.toString();
  }

  /// Writes the members `unused` and `describe` of the mock, from all its [queues].
  static void _writeTotals(StringBuffer out, Iterable<String> queues) => out
    ..writeln('  /// The number of answers of all queues that no call used.')
    ..writeln('  int get unused => ${queues.map((queue) => '$queue.unused').join(' + ')};')
    ..writeln()
    ..writeln('  /// The report of all queues: each answer and each call.')
    ..writeln("  String describe() => [${queues.map((queue) => '$queue.describe()').join(', ')}].join('\\n');")
    ..writeln();

  /// Gives the name of the queue of each answer type. A queue does not get the name of a method.
  ///
  /// If there is one queue only, its name is `mk`.
  Map<String, String> _queues() {
    final queues = <String, String>{};
    final names = {for (final method in methods) method.name};
    for (final method in methods) {
      final answer = method.answer;
      if (queues.containsKey(answer.text)) continue;
      var queue = _queueName(answer.type);
      for (var i = 2; names.contains(queue); i++) {
        queue = '${_queueName(answer.type)}$i';
      }
      names.add(queue);
      queues[answer.text] = queue;
    }
    if (queues.length == 1) queues[queues.keys.single] = 'mk';
    return queues;
  }

  /// Writes the field of the [entry] queue, with the [label] of its reports.
  void _writeQueue(StringBuffer out, String label, ({String answer, String queue}) entry) {
    final users = [
      for (final method in methods)
        if (method.answer.text == entry.answer) '`${method.name}`',
    ];
    out
      ..writeln('  /// The answers and the calls of the methods that give `${entry.answer}`: ${users.join(', ')}.')
      ..writeln("  final ${entry.queue} = MkQueue<${name}Call, ${entry.answer}>(name: '$label');")
      ..writeln();
  }

  /// The fake that gives each call to a function, and records nothing.
  String writeFake() {
    final out = StringBuffer()
      ..writeln('/// A [$name] that gives each call to the function [answer], and records nothing.')
      ..writeln('final class Fake$name implements $name {')
      ..writeln('  /// Makes the fake. The [answer] function gives the answer of each call. The answer must have the')
      ..writeln('  /// type that the method gives in its `Future`.')
      ..writeln('  Fake$name.handler(this.answer);')
      ..writeln()
      ..writeln('  /// Gives the answer of each call.')
      ..writeln('  final Future<Object?> Function(${name}Call call) answer;')
      ..writeln();
    for (final method in methods) {
      out
        ..writeln('  @override')
        ..writeln(_fakeMethod(method))
        ..writeln();
    }
    out.writeln('}');
    return out.toString();
  }
}

/// Gives the source of the [method] of a fake. It gives the call to the function `answer`.
String _fakeMethod(_Method method) {
  final answer = method.answer.text;
  if (answer == 'void') {
    return '  Future<void> ${method.name}(${method.signature}) async {\n'
        '    await ${method.member('answer')}(${method.newCall});\n  }';
  }
  return '  Future<$answer> ${method.name}(${method.signature}) async => '
      '(await ${method.member('answer')}(${method.newCall})) as $answer;';
}

/// The names of the members of `Mk<I>` and `Fake<I>`. A method of the interface cannot have one of these names.
const _reserved = {'unused', 'describe', 'answer', 'handler'};

/// The name of the queue of the answer [type]: `Checked<Note?>` gives `mkNoteOrNull`.
String _queueName(DartType type) {
  final inner = switch (type) {
    InterfaceType(:final element, :final typeArguments)
        when element.name == 'Checked' &&
            (element.library.uri.toString().startsWith('package:cadence_contract/')) &&
            typeArguments.length == 1 =>
      typeArguments.single,
    _ => type,
  };
  return 'mk${_words(inner)}';
}

/// The words of the name of [type]: `List<Note>` gives `ListOfNote`.
String _words(DartType type) {
  if (type is VoidType) return 'Void';
  final suffix = type.nullabilitySuffix == .question ? 'OrNull' : '';
  final String base;
  if (type is InterfaceType) {
    final name = type.element.name ?? 'Type';
    final arguments = type.typeArguments.map(_words).join('And');
    base = arguments.isEmpty ? name : '${name}Of$arguments';
  } else {
    base = type.getDisplayString().replaceAll(RegExp('[^A-Za-z0-9]'), '');
  }
  return '${base[0].toUpperCase()}${base.substring(1)}$suffix';
}

/// A method of an interface.
final class _Method {
  _Method(this.element);

  final MethodElement element;

  String get name => element.name ?? '';

  /// The name of the call class: `findById` gives `FindByIdCall`.
  String get callName => '${name[0].toUpperCase()}${name.substring(1)}Call';

  List<FormalParameterElement> get parameters => element.formalParameters;

  /// Gives the text that refers to the member [name] of the test class. If a parameter has the same name, the text
  /// starts with `this.`.
  String member(String name) => parameters.any((parameter) => parameter.name == name) ? 'this.$name' : name;

  /// The type in the `Future` of the method, and its source.
  ({DartType type, String text}) get answer {
    final future = element.returnType as InterfaceType;
    final type = future.typeArguments.isEmpty ? future : future.typeArguments.single;
    return (type: type, text: type.getDisplayString());
  }

  /// The parameters of the method as source, with their default values.
  String get signature {
    final required = [for (final parameter in parameters.where((p) => p.isRequiredPositional)) _source(parameter)];
    final optional = [for (final parameter in parameters.where((p) => p.isOptionalPositional)) _source(parameter)];
    final named = [for (final parameter in parameters.where((p) => p.isNamed)) _source(parameter)];
    return [
      ...required,
      if (optional.isNotEmpty) '[${optional.join(', ')}]',
      if (named.isNotEmpty) '{${named.join(', ')}}',
    ].join(', ');
  }

  /// Gives the source of the [parameter]: its type, its name and its default value.
  static String _source(FormalParameterElement parameter) {
    final value = parameter.defaultValueCode;
    return [
      if (parameter.isRequiredNamed) 'required ',
      '${parameter.type.getDisplayString()} ${parameter.name ?? ''}',
      if (value != null) ' = $value',
    ].join();
  }

  /// The source that makes the call of this method from its parameters.
  String get newCall {
    final arguments = [
      for (final parameter in parameters)
        parameter.isNamed ? '${parameter.name ?? ''}: ${parameter.name ?? ''}' : parameter.name,
    ];
    return '$callName(${arguments.join(', ')})';
  }

  /// The call class, with one field for each parameter.
  String writeCall(String interface) {
    final text = [for (final parameter in parameters) '${parameter.name ?? ''}: \$${parameter.name ?? ''}'].join(', ');
    return [
      '/// A call of [$interface.$name].',
      'final class $callName extends ${interface}Call {',
      '  /// Makes the call with the arguments of the method.',
      '  $callName(${_callArguments()});',
      '',
      for (final parameter in parameters)
        '  /// The argument `${parameter.name ?? ''}`.\n  final ${parameter.type.getDisplayString()} ${parameter.name ?? ''};\n',
      '  @override',
      "  String toString() => '$callName($text)';",
      '}',
    ].join('\n');
  }

  /// Gives the parameters of the constructor of the call class: a field for each parameter of the method.
  String _callArguments() {
    final positional = [
      for (final parameter in parameters.where((p) => p.isPositional)) 'this.${parameter.name ?? ''}',
    ];
    final named = [for (final parameter in parameters.where((p) => p.isNamed)) 'required this.${parameter.name ?? ''}'];
    return [...positional, if (named.isNotEmpty) '{${named.join(', ')}}'].join(', ');
  }
}
