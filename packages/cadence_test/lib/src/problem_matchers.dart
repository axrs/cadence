part of 'issue_matchers.dart';

final class _HasProblem extends Matcher {
  const _HasProblem(this._status, this._issues);

  final Matcher? _status;
  final Matcher? _issues;

  /// The problem body of [item], or the reason why it has no problem body.
  static (Map<Object?, Object?>?, String) _problem(Object? item) {
    if (item is! MkResponse) return (null, 'is not an MkResponse');
    final type = item.contentType?.essence;
    if (type == null || !type.startsWith('application/problem+')) {
      return (null, 'has the content type ${type ?? 'none'}, not a problem type');
    }
    return switch (item.data) {
      final Map<Object?, Object?> body when body['issues'] is List<Object?> => (body, ''),
      // The body is decoded JSON, and each JSON value gives a text.
      // ignore: avoid-default-tostring
      _ => (null, 'has a body that is not a problem: ${item.decoded}'),
    };
  }

  @override
  bool matches(Object? item, Map<Object?, Object?> matchState) {
    final (body, _) = _problem(item);
    if (body == null) return false;
    return (_status?.matches(body['status'], matchState) ?? true) && (_issues?.matches(body['issues'], {}) ?? true);
  }

  @override
  Description describe(Description description) {
    description.add('an MkResponse with a problem');
    if (_status case final status?) description.add(', status ').addDescriptionOf(status);
    if (_issues case final issues?) description.add(', issues ').addDescriptionOf(issues);
    return description;
  }

  @override
  Description describeMismatch(
    Object? item,
    Description mismatchDescription,
    Map<Object?, Object?> matchState,
    bool verbose,
  ) {
    final (body, reason) = _problem(item);
    if (body == null) return mismatchDescription.add(reason);
    return mismatchDescription.add(
      'has a problem with status ${body['status'] ?? 'none'} and the issues ${_show(body['issues']! as List<Object?>)}',
    );
  }
}

final class _OnChecked extends Matcher {
  const _OnChecked(this._inner, {required this.pass});

  final bool pass;
  final Matcher? _inner;

  Object? _content(Checked<Object?> checked) => switch (checked) {
    Pass(:final value) => value,
    Fail(:final issues) => issues,
  };

  @override
  bool matches(Object? item, Map<Object?, Object?> matchState) {
    if (item is! Checked<Object?> || item.isPass != pass) return false;
    final content = _content(item);
    return _inner?.matches(content, matchState) ?? true;
  }

  @override
  Description describe(Description description) {
    description.add(pass ? 'a Pass' : 'a Fail');
    if (_inner case final inner?) {
      description.add(pass ? ' with a value that is ' : ' with issues that are ').addDescriptionOf(inner);
    }
    return description;
  }

  @override
  Description describeMismatch(
    Object? item,
    Description mismatchDescription,
    Map<Object?, Object?> matchState,
    bool verbose,
  ) {
    if (item is! Checked<Object?>) return mismatchDescription.add('is not a Checked');
    switch (item) {
      case Fail(:final issues) when pass:
        return mismatchDescription.add('is a Fail with the issues ${_show(issues)}');
      case Pass(:final value) when !pass:
        return mismatchDescription.add('is a Pass with the value ').addDescriptionOf(value);
      case Pass() || Fail():
        final content = _content(item);
        if (content is Issues) mismatchDescription.add('has the issues ${_show(content)}, ');
        return _inner!.describeMismatch(content, mismatchDescription, matchState, verbose);
    }
  }
}
