/// The rule for an object, with a reader that gives typed fields and collects every issue.
library;

import '../checked.dart';
import '../data.dart';
import '../issue.dart';
import '../issue_kind.dart';
import '../issue_path.dart';
import '../issues.dart';
import '../patch.dart';
import '../schema.dart';
import 'rule_support.dart';

/// The function that reads the fields of an object with [ObjectReader], and makes the value with
/// [ObjectReader.build].
typedef ObjectBuilder<T> = Checked<T> Function(ObjectReader f);

/// The result of one read: a box that holds the value of a field after the read passed.
///
/// A read does not give the value at once, because the reader must continue after an issue and collect every issue.
/// Read [value] only in the function of `build`, or in an [ObjectReader.check] rule that names the field. The reader
/// calls these functions only if the reads passed. Do not read the value of a field that did not pass. It throws a
/// `StateError`, because this is an error in the code.
abstract interface class Field<T> {
  /// The value of the field.
  T get value;
}

/// Reads the fields of one object, and collects the issues of all fields.
///
/// Each read parses its field at once. The issues have the key of the field at the start of their path.
abstract interface class ObjectReader {
  /// Reads the field [key] with [schema]. The field must be present, and its value must not be `null`.
  ///
  /// If the key is not in the object, the issue is `Required` at the key. If the value is `null`, the issue is
  /// `NullNotAllowed`.
  Field<T> required<T>(String key, Schema<T> schema);

  /// Reads the field [key] with [schema]. The field must be present, but its value can be `null`.
  ///
  /// If the key is not in the object, the issue is `Required` at the key. An outgoing contract uses this read,
  /// because each key of an outgoing object is present.
  Field<T?> nullable<T>(String key, Schema<T> schema);

  /// Reads the field [key] with [schema]. If the key is not in the object, or its value is `null`, the field is
  /// `null`.
  Field<T?> optional<T>(String key, Schema<T> schema);

  /// Reads the field [key] with [schema]. If the key is not in the object, the field is [fallback].
  ///
  /// If the value is `null`, the issue is `NullNotAllowed`. To accept `null`, use [optional].
  Field<T> withDefault<T>(String key, Schema<T> schema, T fallback);

  /// Reads the field [key] of a JSON merge patch (RFC 7396) with [schema].
  ///
  /// A missing key is `Patch.absent`, and a value is `Patch.set`. If [clearable] is `true`, `null` is
  /// `Patch.cleared`. Else `null` is the issue `NullNotAllowed`, because the field must keep a value.
  Field<Patch<T>> patch<T>(String key, Schema<T> schema, {bool clearable = false});

  /// Requires the fields [keys] together, for example an amount and its currency.
  ///
  /// The object must have all the keys or none of them. If it has the keys, their values must be all `null` or all
  /// not `null`. A key with `null` is in the object. If the group is not complete, the issue is one `Inconsistent`
  /// with the rule `together` and all the [keys]. Its path is the first key that is missing or that differs.
  /// The reads of the fields give their own issues.
  void together(List<String> keys);

  /// Runs [rule], a rule that reads more than one field, if all [fields] passed.
  ///
  /// If [fields] is empty, the reader runs [rule] only if all fields until now passed. The issues of [rule] are
  /// relative to the object, for example `IssuePath.body / 'postcode'`.
  void check(Checked<void> Function() rule, {List<String> fields = const []});

  /// Gives a `Fail` with all issues, or a `Pass` with the value that [construct] makes.
  ///
  /// If the rule is strict, each key that no read named is an `UnknownField`. If the key is near to a known key, the
  /// issue has a `DidYouMean` hint. The reader calls [construct] only if there are no issues.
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
  ///
  /// If [strict] is `true`, a key that the builder does not read is an `UnknownField`. Incoming objects are strict.
  /// A row from a store is not strict, because a column can contain more keys.
  const ObjectRule(this.builder, {this.strict = true, this.description});

  /// Reads the fields and makes the value.
  final ObjectBuilder<T> builder;

  /// Whether a key that the builder does not read is an issue.
  final bool strict;

  /// A description for people, or `null`.
  final String? description;

  @override
  Checked<T> check(Object? data, ParseContext context) {
    // Under `Coercion.fromText`, an empty text is an empty object. XML gives an empty element `<x/>` as an empty text.
    if (data == '' && context.coercion == .fromText) return check(const <String, Object?>{}, context);
    if (data is! Map<String, Object?>) return mismatch(.object, data);
    final backstop = context.policy.maxKeysPerObject;
    if (data.length > backstop) {
      return Fail(Issues.single(TooLarge(Bound(measure: .items, limit: backstop))));
    }
    return builder(_Reader(data, context, strict: strict && !context.ignoreUnknownFields));
  }

  /// Returns the description of an object, with a child for each field, in the sequence of the reads.
  ///
  /// The builder runs once with a reader that records the reads and parses nothing. The constraint `required` lists
  /// the keys that must be present. A field that accepts `null` has `nullable: true`. A field with a fallback has
  /// `default`, if the fallback is Data. A rule that is not strict has `strict: false`.
  ///
  /// The description is the same on each run, so a contract snapshot can compare it.
  @override
  SchemaDescription describe() {
    final reader = _Describer();
    try {
      builder(reader);
    } on Object {
      // A builder can read a field before `build`. The reads until then are in the description.
    }
    return SchemaDescription(
      'object',
      constraints: {
        if (reader.requiredKeys.isNotEmpty) 'required': reader.requiredKeys,
        if (!strict) 'strict': false,
        if (reader.groups.isNotEmpty) 'together': reader.groups,
      },
      children: reader.children,
      description: description,
    );
  }
}

/// A reader that records the fields for [ObjectRule.describe]. It parses nothing.
final class _Describer implements ObjectReader {
  final List<String> requiredKeys = [];
  final Map<String, SchemaDescription> children = {};
  final List<List<String>> groups = [];

  Field<T> _record<T>(
    String key,
    Schema<Object?> schema, {
    required bool present,
    Map<String, Object?> more = const {},
  }) {
    if (present) requiredKeys.add(key);
    final inner = schema.describe();
    children[key] = more.isEmpty ? inner : inner.constrained(more);
    return _Field<T>.failed(key);
  }

  @override
  Field<T> required<T>(String key, Schema<T> schema) => _record(key, schema, present: true);

  @override
  Field<T?> nullable<T>(String key, Schema<T> schema) =>
      _record(key, schema, present: true, more: const {'nullable': true});

  @override
  Field<T?> optional<T>(String key, Schema<T> schema) =>
      _record(key, schema, present: false, more: const {'nullable': true});

  @override
  Field<T> withDefault<T>(String key, Schema<T> schema, T fallback) =>
      _record(key, schema, present: false, more: {if (Data.isData(fallback)) 'default': fallback});

  @override
  Field<Patch<T>> patch<T>(String key, Schema<T> schema, {bool clearable = false}) =>
      _record(key, schema, present: false, more: {if (clearable) 'nullable': true});

  @override
  void together(List<String> keys) => groups.add([...keys]);

  @override
  void check(Checked<void> Function() rule, {List<String> fields = const []}) {}

  @override
  Checked<T> build<T>(T Function() construct) => Fail(Issues.single(const Internal()));
}

final class _Reader implements ObjectReader {
  _Reader(this._data, this._context, {required this.strict});

  final Map<String, Object?> _data;
  final ParseContext _context;
  final bool strict;
  final List<Issue> _issues = [];
  final Set<String> _failed = {};
  final Set<String> _known = {};

  @override
  Field<T> required<T>(String key, Schema<T> schema) => switch (_read(key)) {
    _Absent() => _fail(key, [_issue(const Required(), key)]),
    _Present(value: null) => _fail(key, [_issue(const NullNotAllowed(), key)]),
    _Present(:final value) => _parse(key, schema, value),
  };

  @override
  Field<T?> nullable<T>(String key, Schema<T> schema) => switch (_read(key)) {
    _Absent() => _fail(key, [_issue(const Required(), key)]),
    _Present(value: null) => _Field<T?>.passed(key, null),
    _Present(:final value) => _parse(key, schema, value),
  };

  @override
  Field<T?> optional<T>(String key, Schema<T> schema) => switch (_read(key)) {
    _Absent() || _Present(value: null) => _Field<T?>.passed(key, null),
    _Present(:final value) => _parse(key, schema, value),
  };

  @override
  Field<T> withDefault<T>(String key, Schema<T> schema, T fallback) => switch (_read(key)) {
    _Absent() => _Field.passed(key, fallback),
    _Present(value: null) => _fail(key, [_issue(const NullNotAllowed(), key)]),
    _Present(:final value) => _parse(key, schema, value),
  };

  @override
  Field<Patch<T>> patch<T>(String key, Schema<T> schema, {bool clearable = false}) => switch (_read(key)) {
    _Absent() => _Field.passed(key, Patch<T>.absent()),
    _Present(value: null) when clearable => _Field.passed(key, Patch<T>.cleared()),
    _Present(value: null) => _fail(key, [_issue(const NullNotAllowed(), key)]),
    // The cases of `null` come first on purpose: they give their result also after the cap of the issues.
    // ignore: prefer-specific-cases-first
    _Present() when isCapped(_issues, _context) => _skip(key),
    _Present(:final value) => switch (schema.parse(value, context: _context)) {
      Pass(value: final parsed) => _Field.passed(key, Patch.set(parsed)),
      Fail(:final issues) => _fail(key, issues.prefixed(FieldKey(key))),
    },
  };

  /// Marks [key] as known, and gives its value or `_Absent`.
  _Read _read(String key) {
    _known.add(key);
    return _data.containsKey(key) ? _Present(_data[key]) : const _Absent();
  }

  static Issue _issue(IssueKind kind, String key) => .new(kind, at: IssuePath([FieldKey(key)]));

  /// Parses the value of [key]. If the issues are at the cap, skips the parse, because its issues are not kept.
  Field<T> _parse<T>(String key, Schema<T> schema, Object? value) {
    if (isCapped(_issues, _context)) return _skip(key);
    return switch (schema.parse(value, context: _context)) {
      Pass(:final value) => _Field.passed(key, value),
      Fail(:final issues) => _fail(key, issues.prefixed(FieldKey(key))),
    };
  }

  /// Marks [key] as failed with no issue. The reader at the cap uses it for a value that it does not parse.
  Field<T> _skip<T>(String key) {
    _failed.add(key);
    return _Field<T>.failed(key);
  }

  Field<T> _fail<T>(String key, Iterable<Issue> issues) {
    _failed.add(key);
    _issues.addAll(issues);
    capIssues(_issues, _context);
    return _Field<T>.failed(key);
  }

  @override
  void together(List<String> keys) {
    final missing = [
      for (final key in keys)
        if (!_data.containsKey(key)) key,
    ];
    final cleared = [
      for (final key in keys)
        if (_data.containsKey(key) && _data[key] == null) key,
    ];
    final odd = switch ((missing.length, cleared.length)) {
      // No key is missing: all values, or all `null`, is complete. Else the first `null` is odd.
      (0, final nulls) => nulls == 0 || nulls == keys.length ? null : cleared.firstOrNull,
      // No key is in the object: the group is complete.
      (final absent, _) when absent == keys.length => null,
      _ => missing.firstOrNull,
    };
    if (odd == null) return;
    _issues.add(_issue(Inconsistent([...keys], 'together'), odd));
    capIssues(_issues, _context);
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
  Checked<T> build<T>(T Function() construct) {
    if (strict) {
      for (final key in _data.keys.where((key) => !_known.contains(key))) {
        final near = nearestKey(key, _known);
        _issues.add(
          Issue(UnknownField(key), at: IssuePath([FieldKey(key)]), hint: near == null ? null : DidYouMean(near)),
        );
        if (!capIssues(_issues, _context)) break;
      }
    }
    return switch (Issues.tryOf(_issues)) {
      final found? => Fail(found),
      null => Pass(construct()),
    };
  }
}

/// The result of a read of one key.
sealed class _Read {
  const _Read();
}

final class _Absent extends _Read {
  const _Absent();
}

final class _Present extends _Read {
  const _Present(this.value);

  final Object? value;
}

final class _Field<T> implements Field<T> {
  _Field.passed(this.key, T value) : _value = value, _passed = true;

  _Field.failed(this.key) : _value = null, _passed = false;

  final String key;
  final T? _value;
  final bool _passed;

  @override
  T get value {
    if (!_passed) throw StateError('The field "$key" did not pass. Read it only after it passed.');
    return _value as T;
  }
}
