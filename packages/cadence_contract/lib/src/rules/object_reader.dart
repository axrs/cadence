part of 'object_rule.dart';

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
    capIssues(_context, _issues);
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
    capIssues(_context, _issues);
  }

  @override
  void check(Checked<void> Function() rule, {List<String> fields = const []}) {
    final ready = fields.isEmpty ? _issues.isEmpty : fields.every((field) => !_failed.contains(field));
    if (!ready) return;
    if (rule() case Fail(:final issues)) {
      _issues.addAll(issues);
      capIssues(_context, _issues);
    }
  }

  @override
  Checked<T> build<T>(T Function() construct) {
    if (strict) {
      for (final key in _data.keys.where((key) => !_known.contains(key))) {
        final near = nearestKey(_known, key);
        _issues.add(
          Issue(UnknownField(key), at: IssuePath([FieldKey(key)]), hint: near == null ? null : DidYouMean(near)),
        );
        if (!capIssues(_context, _issues)) break;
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
