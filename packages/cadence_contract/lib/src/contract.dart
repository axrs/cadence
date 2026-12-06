/// A named public shape that goes both ways: Data to a value, and a value to Data.
library;

import 'checked.dart';
import 'data.dart';
import 'issue.dart';
import 'issue_kind.dart';
import 'issues.dart';
import 'schema.dart';

/// A named, two-way public shape.
///
/// The [schema] makes a value from Data. The [toData] function makes Data from a value. On the server, an incoming
/// contract uses the [schema], and an outgoing contract uses [toData]. On a client, it is the opposite.
///
/// ```dart
/// static const contract = Contract<OutgoingMoney>(name: 'OutgoingMoney', schema: _schema, toData: _toData);
/// ```
final class Contract<T> {
  /// Makes the contract [name] with the [schema] and the [toData] function.
  const Contract({required this.name, required this.schema, required this.toData});

  /// The name of the shape, for example `OutgoingProduct`. A contract has no version. An endpoint has the version.
  final String name;

  /// Makes a value from Data.
  final Schema<T> schema;

  /// Makes Data from a value.
  final Object? Function(T value) toData;

  /// Makes the Data of [value] with [toData]. This method does not examine the Data.
  ///
  /// Use this method if the static type of the contract is wider than its real type, for example
  /// `Contract<Object?>`. Then a read of the [toData] field fails the type check of Dart, but this method does not.
  /// If [toData] throws, this method throws.
  Object? dataOf(T value) => toData(value);

  /// Parses [data] with the [schema]. This method does not throw.
  ///
  /// If [data] does not agree with the [schema], gives a `Fail` with every issue.
  Checked<T> parse(Object? data, {ParseContext context = const ParseContext()}) => schema.parse(data, context: context);

  /// Makes the Data of [value], and makes sure that the [schema] can parse it again.
  ///
  /// If the Data does not parse, the result is a `Fail` with a `ContractViolation`. Its causes are the issues of the
  /// parse. The [direction] tells where the value goes. The default is [Direction.outgoing].
  ///
  /// If [toData] gives a value that is not Data, the result is a `ContractViolation` with no causes. If [toData]
  /// throws, the result is an `Unexpected` issue. This method does not throw.
  Checked<Object?> encode(T value, {Direction direction = .outgoing}) {
    final Object? data;
    try {
      data = toData(value);
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace)));
    }
    if (!Data.isData(data)) return Fail(Issues.of(Issue(ContractViolation(name, direction: direction))));
    return switch (schema.parse(data)) {
      Pass() => Pass(data),
      Fail(:final issues) => Fail(Issues.of(Issue(ContractViolation(name, direction: direction), causes: issues))),
    };
  }

  /// Returns the description of the [schema], with the [name] of the contract.
  ///
  /// The description is the same on each run, so a contract snapshot can compare its `toData` form.
  SchemaDescription describe() => schema.describe().named(name);

  @override
  String toString() => 'Contract($name)';
}
