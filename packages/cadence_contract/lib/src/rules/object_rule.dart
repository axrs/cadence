/// The rule for an object, with a reader that gives typed fields and collects every issue.
library;

import '../checked.dart';
import '../issue.dart';
import '../issue_kind.dart';
import '../issue_path.dart';
import '../issues.dart';
import '../schema.dart';
import 'rule_support.dart';

/// The function that reads the fields of an object with [ObjectReader], and makes the value with
/// [ObjectReader.build].
typedef ObjectBuilder<T> = Checked<T> Function(ObjectReader f);

/// The value of one field of an object. Call it to get the value.
///
/// Read a field only in [ObjectReader.build] or in an [ObjectReader.check] rule that names the field. Then the field
/// passed, and its value is available. Do not read a field that did not pass. It throws a `StateError`, because
/// this is an error in the code.
abstract interface class Field<T> {
  /// Gives the value of the field.
  T call();
}

/// Reads the fields of one object, and collects the issues of all fields.
///
/// Each read parses its field at once. The issues have the key of the field at the start of their path.
abstract interface class ObjectReader {
  /// Reads the field [key] with [schema]. The field must be present.
  ///
  /// If the key is not in the object, the issue is `Required` at the key.
  Field<T> required<T>(String key, Schema<T> schema);

  /// Runs [rule], a rule that reads more than one field, if all [fields] passed.
  ///
  /// If [fields] is empty, the reader runs [rule] only if all fields until now passed. The issues of [rule] are
  /// relative to the object, for example `IssuePath.body / 'postcode'`.
  void check(Checked<void> Function() rule, {List<String> fields = const []});

  /// Gives a `Fail` with all issues, or a `Pass` with the value that [construct] makes.
  ///
  /// The reader calls [construct] only if there are no issues.
  Checked<T> build<T>(T Function() construct);
}

/// A rule for an object. The [builder] reads the fields with an [ObjectReader].
///
/// ```dart
/// static Checked<Address> _address(ObjectReader f) {
///   final lines = f.required('lines', const Many(AddressRules.line, minItems: 1, maxItems: 3));
///   final postcode = f.required('postcode', AddressRules.postcode);
///   return f.build(() => Address(lines: lines(), postcode: postcode()));
/// }
///
/// static const address = ObjectRule(_address);
/// ```
final class ObjectRule<T> extends Schema<T> {
  /// Makes a rule for an object that [builder] reads.
  const ObjectRule(this.builder, {this.description});

  /// Reads the fields and makes the value.
  final ObjectBuilder<T> builder;

  /// A description for people, or `null`.
  final String? description;

  @override
  Checked<T> check(Object? data, ParseContext context) {
    if (data is! Map<String, Object?>) return mismatch(DataType.object, data);
    final backstop = context.policy.maxKeysPerObject;
    if (data.length > backstop) {
      return Fail(Issues.single(TooLarge(Bound(measure: Measure.items, limit: backstop))));
    }
    return builder(_Reader(data, context));
  }

  /// Returns the description of an object.
  ///
  /// The description does not list the fields, because the reader knows them only during a parse.
  @override
  SchemaDescription describe() => SchemaDescription('object', description: description);
}

final class _Reader implements ObjectReader {
  _Reader(this._data, this._context);

  final Map<String, Object?> _data;
  final ParseContext _context;
  final List<Issue> _issues = [];
  final Set<String> _failed = {};

  @override
  Field<T> required<T>(String key, Schema<T> schema) {
    final at = FieldKey(key);
    if (!_data.containsKey(key)) {
      return _fail(key, [
        Issue(const Required(), at: IssuePath([at])),
      ]);
    }
    return switch (schema.parse(_data[key], context: _context)) {
      Pass(:final value) => _Field.passed(key, value),
      Fail(:final issues) => _fail(key, issues.prefixed(at)),
    };
  }

  Field<T> _fail<T>(String key, Iterable<Issue> issues) {
    _failed.add(key);
    _issues.addAll(issues);
    capIssues(_issues, _context);
    return _Field<T>.failed(key);
  }

  @override
  void check(Checked<void> Function() rule, {List<String> fields = const []}) {
    final ready = fields.isEmpty ? _issues.isEmpty : fields.every((field) => !_failed.contains(field));
    if (!ready) return;
    if (rule() case Fail(:final issues)) {
      _issues.addAll(issues);
      capIssues(_issues, _context);
    }
  }

  @override
  Checked<T> build<T>(T Function() construct) =>
      _issues.isEmpty ? Pass(construct()) : Fail(Issues.of(_issues.first, _issues.skip(1)));
}

final class _Field<T> implements Field<T> {
  _Field.passed(this.key, T value) : _value = value, _passed = true;

  _Field.failed(this.key) : _value = null, _passed = false;

  final String key;
  final T? _value;
  final bool _passed;

  @override
  T call() {
    if (!_passed) throw StateError('The field "$key" did not pass. Read it only after it passed.');
    return _value as T;
  }
}
