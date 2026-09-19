/// The incoming contract of a whole request: the path, the query and the headers.
library;

import '../checked.dart';
import '../issue.dart';
import '../issue_kind.dart';
import '../issue_path.dart';
import '../issues.dart';
import '../rules/object_rule.dart';
import '../rules/rule_support.dart';
import '../schema.dart';

/// The parts of a request that a [RequestContract] reads on the server.
///
/// The engine makes these parts from the request. The names of the [headers] are in lower case. A query parameter or
/// a header that occurs more than one time has more than one value.
final class RequestParts {
  /// Makes the parts of a request.
  const RequestParts({this.path = const {}, this.query = const {}, this.headers = const {}, this.cookies = const {}});

  /// The parameters of the path template, for example `{'productId': 'prd_1'}`.
  final Map<String, String> path;

  /// The parameters of the query string, with all the values of each name.
  final Map<String, List<String>> query;

  /// The headers, with all the values of each name. The names are in lower case.
  final Map<String, List<String>> headers;

  /// The cookies, by name.
  final Map<String, String> cookies;
}

/// The parts of a request that a client sends. A [RequestContract] makes them with its `toRequest` function.
final class ClientRequestParts {
  /// Makes the parts of a request.
  const ClientRequestParts({this.path = const {}, this.query = const {}, this.headers = const {}});

  /// The values of the parameters of the path template.
  final Map<String, String> path;

  /// The parameters of the query string. A value is a `String`, or a `List<String>` for a repeated parameter.
  final Map<String, Object> query;

  /// The headers.
  final Map<String, String> headers;
}

/// The function that reads a request with a [RequestReader], and makes the value with [RequestReader.build].
typedef RequestBuilder<T> = Checked<T> Function(RequestReader r);

/// Reads the parts of one request, and collects the issues of all parts.
///
/// Each read parses its value at once with `Coercion.fromText`. Each issue has its source and a pointer, for example
/// `/path/productId` or `/query/include/1`.
abstract interface class RequestReader {
  /// Reads the path parameter [name] with [schema]. If the parameter is not there, the issue is `Required`.
  Field<T> path<T>(String name, Schema<T> schema);

  /// Reads the query parameter [name] with [schema]. If the parameter is not there, the field is `null`.
  ///
  /// A parameter that occurs one time is a text. A parameter that occurs more than one time is a list of texts.
  Field<T?> query<T>(String name, Schema<T> schema);

  /// Reads the query parameter [name] with [schema]. If the parameter is not there, the field is [fallback].
  Field<T> queryOr<T>(String name, Schema<T> schema, T fallback);

  /// Reads the header [name] with [schema]. The name is not case-sensitive. If the header is not there, the field
  /// is `null`.
  Field<T?> header<T>(String name, Schema<T> schema);

  /// Reads the cookie [name] with [schema]. If the cookie is not there, the field is `null`.
  Field<T?> cookie<T>(String name, Schema<T> schema);

  /// Makes each query parameter that no read named an `UnknownField`. The check occurs in [build].
  void rejectUnknownQuery();

  /// Gives a `Fail` with all issues, or a `Pass` with the value that [construct] makes.
  ///
  /// The reader calls [construct] only if there are no issues.
  Checked<T> build<T>(T Function() construct);
}

/// The incoming contract of a whole request. One contract for each endpoint reads the path, the query and the
/// headers, so all issues come back in one response.
///
/// ```dart
/// static const contract = RequestContract<IncomingGetProduct>(name: 'IncomingGetProduct', read: _read);
/// ```
final class RequestContract<I> {
  /// Makes the contract [name] with the [read] function, and the [toRequest] function for a client.
  const RequestContract({required this.name, required this.read, this.toRequest});

  /// The name of the contract, for example `IncomingGetProduct`.
  final String name;

  /// Reads a request on the server.
  final RequestBuilder<I> read;

  /// Makes the parts of a request on a client, or `null` if the contract is for the server only.
  final ClientRequestParts Function(I value)? toRequest;

  /// Reads [parts] with [read]. The issues of all parts come back in one `Fail`.
  ///
  /// If [read] throws, the result is an `Unexpected` issue. This method does not throw.
  Checked<I> parse(RequestParts parts, {ContractPolicy policy = const ContractPolicy()}) {
    try {
      return read(_Reader(parts, policy));
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace)));
    }
  }

  @override
  String toString() => 'RequestContract($name)';
}

final class _Reader implements RequestReader {
  _Reader(this._parts, ContractPolicy policy) : _context = ParseContext.forSource(IssueSource.query, policy: policy);

  final RequestParts _parts;
  final ParseContext _context;
  final List<Issue> _issues = [];
  final Set<String> _readQuery = {};
  bool _rejectUnknownQuery = false;

  @override
  Field<T> path<T>(String name, Schema<T> schema) => switch (_parts.path[name]) {
    null => _fail(name, Issues.single(const Required()), IssueSource.path),
    final value => _parse(name, schema, value, IssueSource.path),
  };

  @override
  Field<T?> query<T>(String name, Schema<T> schema) {
    _readQuery.add(name);
    return _optional(name, schema, _parts.query[name], IssueSource.query);
  }

  @override
  Field<T> queryOr<T>(String name, Schema<T> schema, T fallback) {
    _readQuery.add(name);
    return switch (_texts(_parts.query[name])) {
      null => _Field.passed(fallback),
      final value => _parse(name, schema, value, IssueSource.query),
    };
  }

  @override
  Field<T?> header<T>(String name, Schema<T> schema) =>
      _optional(name.toLowerCase(), schema, _parts.headers[name.toLowerCase()], IssueSource.header);

  @override
  Field<T?> cookie<T>(String name, Schema<T> schema) => _optional(
    name,
    schema,
    switch (_parts.cookies[name]) {
      null => null,
      final value => [value],
    },
    IssueSource.cookie,
  );

  @override
  void rejectUnknownQuery() => _rejectUnknownQuery = true;

  @override
  Checked<T> build<T>(T Function() construct) {
    if (_rejectUnknownQuery) {
      for (final name in _parts.query.keys.where((name) => !_readQuery.contains(name))) {
        final near = nearestKey(name, _readQuery);
        _issues.add(
          Issue(
            UnknownField(name),
            at: IssuePath([FieldKey(name)]),
            hint: near == null ? null : DidYouMean(near),
          ).under(IssueSource.query),
        );
        if (!capIssues(_issues, _context)) break;
      }
    }
    return _issues.isEmpty ? Pass(construct()) : Fail(Issues.of(_issues.first, _issues.skip(1)));
  }

  Field<T?> _optional<T>(String name, Schema<T> schema, List<String>? values, IssueSource source) =>
      switch (_texts(values)) {
        null => _Field<T?>.passed(null),
        final value => _parse<T?>(name, schema, value, source),
      };

  /// Gives one text for one value, a list for more than one value, and `null` for no value.
  static Object? _texts(List<String>? values) => switch (values) {
    null || [] => null,
    [final single] => single,
    final values => values,
  };

  Field<T> _parse<T>(String name, Schema<T> schema, Object value, IssueSource source) =>
      switch (schema.parse(value, context: _context)) {
        Pass(:final value) => _Field.passed(value),
        Fail(:final issues) => _fail(name, issues, source),
      };

  Field<T> _fail<T>(String name, Issues issues, IssueSource source) {
    _issues.addAll(issues.prefixed(FieldKey(name)).under(source));
    capIssues(_issues, _context);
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
  T call() {
    if (!_passed) throw StateError('The value "$_name" did not pass. Read it only after it passed.');
    return _value as T;
  }
}
