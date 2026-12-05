part of 'request_contract.dart';

/// A reader that records the reads for [RequestContract.describe]. It parses nothing.
final class _Describer implements RequestReader {
  final Map<String, SchemaDescription> paths = {};
  final Map<String, SchemaDescription> queries = {};
  final Map<String, SchemaDescription> headers = {};
  final Map<String, SchemaDescription> cookies = {};
  SchemaDescription? bodyDescription;

  static SchemaDescription _describe(Schema<Object?> schema, {Object? fallback}) =>
      Data.isData(fallback) && fallback != null
      ? schema.describe().constrained({'default': fallback})
      : schema.describe();

  Field<T> _record<T>(Map<String, SchemaDescription> part, String name, Schema<Object?> schema, {Object? fallback}) {
    part[name] = _describe(schema, fallback: fallback);
    return _Field<T>.failed(name);
  }

  @override
  Field<T> path<T>(String name, Schema<T> schema) => _record(paths, name, schema);

  @override
  Field<T?> query<T>(String name, Schema<T> schema) => _record(queries, name, schema);

  @override
  Field<T> queryOr<T>(String name, Schema<T> schema, T fallback) => _record(queries, name, schema, fallback: fallback);

  @override
  Field<T?> header<T>(String name, Schema<T> schema) => _record(headers, name.toLowerCase(), schema);

  @override
  Field<T?> cookie<T>(String name, Schema<T> schema) => _record(cookies, name, schema);

  @override
  Field<T> body<T>(Schema<T> schema) {
    bodyDescription = _describe(schema);
    return _Field<T>.failed('body');
  }

  @override
  Field<T> bodyOr<T>(Schema<T> schema, T fallback) {
    bodyDescription = _describe(schema, fallback: fallback);
    return _Field<T>.failed('body');
  }

  @override
  Field<PageRequest<S>> page<S extends Enum>(Paging<S> paging) {
    queries.addAll(paging.describe());
    return _Field<PageRequest<S>>.failed('page');
  }

  @override
  Field<T> filters<T>(FilterSet<T> filters) {
    queries['filter'] = filters.describe();
    return _Field<T>.failed('filter');
  }

  @override
  Checked<T> build<T>(T Function() construct) => Fail(Issues.single(const Internal()));
}
