part of 'request_contract.dart';

final class _Reader implements RequestReader {
  _Reader(this._parts, ContractPolicy policy, this._rule, {required bool strictQuery})
    : _strictQuery = strictQuery,
      _context = ParseContext.forSource(.query, policy: policy),
      _bodyContext = ParseContext.forSource(
        .body,
        textBody: _parts.body?.textOnly ?? false,
        policy: policy,
      ) {
    switch ((_rule, _parts.body)) {
      case (BodyRule.none, _?):
        _issues.add(Issue(const UnknownField('body')).under(.body));
      case (BodyRule.required, null):
        _issues.add(Issue(const Required()).under(.body));
      case _:
        break;
    }
  }

  final RequestParts _parts;
  final BodyRule _rule;
  final ParseContext _context;
  final ParseContext _bodyContext;
  final List<Issue> _issues = [];
  final Set<String> _readQuery = {};
  final bool _strictQuery;

  @override
  Field<T> path<T>(String name, Schema<T> schema) => switch (_parts.path[name]) {
    null => _fail(name, Issues.single(const Required()), .path),
    final value => _parse(schema, .path, value, name: name),
  };

  @override
  Field<T?> query<T>(String name, Schema<T> schema) {
    _readQuery.add(name);
    return _optional(schema, .query, _parts.query[name], name: name);
  }

  @override
  Field<T> queryOr<T>(String name, Schema<T> schema, T fallback) {
    _readQuery.add(name);
    return switch (_texts(_parts.query[name])) {
      null => _Field.passed(fallback),
      final value => _parse(schema, .query, value, name: name),
    };
  }

  @override
  Field<T?> header<T>(String name, Schema<T> schema) =>
      _optional(schema, .header, _parts.headers[name.toLowerCase()], name: name.toLowerCase());

  @override
  Field<T?> cookie<T>(String name, Schema<T> schema) => _optional(schema, .cookie, _cookieOf(name), name: name);

  /// Gives the value of the cookie [name] as a list, or `null` if the request has no such cookie.
  List<String>? _cookieOf(String name) => switch (_parts.cookies[name]) {
    null => null,
    final value => [value],
  };

  @override
  Field<T> body<T>(Schema<T> schema) => switch (_parts.body) {
    // A required body that is not there already has its issue.
    null when _rule == .required => _Field<T>.failed('body'),
    null => _fail('body', Issues.single(const Required()), .body, prefix: false),
    final body => _parseBody(schema, body),
  };

  @override
  Field<T> bodyOr<T>(Schema<T> schema, T fallback) => switch (_parts.body) {
    null => _Field.passed(fallback),
    final body => _parseBody(schema, body),
  };

  Field<T> _parseBody<T>(Schema<T> schema, DecodedBody body) {
    // At the cap, the issues of the body are not kept. Thus do not parse it.
    if (isCapped(_issues, _context)) return _Field<T>.failed('body');
    return switch (schema.parse(body.data, context: _bodyContext)) {
      Pass(:final value) => _Field.passed(value),
      Fail(:final issues) => _fail('body', issues, .body, prefix: false),
    };
  }

  @override
  Field<PageRequest<S>> page<S extends Enum>(Paging<S> paging) {
    _readQuery.addAll(['limit', 'sort', 'cursor', if (paging.maxOffset != null) 'offset']);
    return _checked('page', readPage(paging, _context, _parts.query));
  }

  @override
  Field<T> filters<T>(FilterSet<T> filters) {
    _readQuery.addAll(_parts.query.keys.where(isFilterKey));
    return _checked('filter', readFilters(filters, _context, _parts.query));
  }

  Field<T> _checked<T>(String name, Checked<T> result) => switch (result) {
    Pass(:final value) => _Field.passed(value),
    Fail(:final issues) => _fail(name, issues, .query, prefix: false),
  };

  @override
  Checked<T> build<T>(T Function() construct) {
    if (_strictQuery) {
      for (final name in _parts.query.keys.where((name) => !_readQuery.contains(name))) {
        final near = nearestKey(_readQuery, name);
        _issues.add(
          Issue(
            UnknownField(name),
            at: IssuePath([FieldKey(name)]),
            hint: near == null ? null : DidYouMean(near),
          ).under(.query),
        );
        if (!capIssues(_context, _issues)) break;
      }
    }
    return switch (Issues.tryOf(_issues)) {
      final found? => Fail(found),
      null => Pass(construct()),
    };
  }

  Field<T?> _optional<T>(Schema<T> schema, IssueSource source, List<String>? values, {required String name}) =>
      switch (_texts(values)) {
        null => _Field<T?>.passed(null),
        final value => _parse(schema, source, value, name: name),
      };

  /// Gives one text for one value, a list for more than one value, and `null` for no value.
  static Object? _texts(List<String>? values) => switch (values) {
    null || [] => null,
    [final single] => single,
    final values => values,
  };

  Field<T> _parse<T>(Schema<T> schema, IssueSource source, Object value, {required String name}) {
    // At the cap, the issues of the value are not kept. Thus do not parse it.
    if (isCapped(_issues, _context)) return _Field<T>.failed(name);
    return switch (schema.parse(value, context: _context)) {
      Pass(:final value) => _Field.passed(value),
      Fail(:final issues) => _fail(name, issues, source),
    };
  }

  Field<T> _fail<T>(String name, Issues issues, IssueSource source, {bool prefix = true}) {
    _issues.addAll((prefix ? issues.prefixed(FieldKey(name)) : issues).under(source));
    capIssues(_context, _issues);
    return _Field<T>.failed(name);
  }
}

final class _Field<T> implements Field<T> {
  _Field.passed(T value) : _value = value, _passed = true, _name = null;

  _Field.failed(String name) : _value = null, _passed = false, _name = name;

  final T? _value;
  final bool _passed;
  final String? _name;

  @override
  T get value {
    if (!_passed) throw StateError('The value "${_name ?? ''}" did not pass. Read it only after it passed.');
    return _value as T;
  }
}
