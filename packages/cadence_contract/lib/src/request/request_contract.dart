/// The incoming contract of a whole request: the path, the query, the headers, the cookies and the body.
library;

import '../checked.dart';
import '../contract.dart';
import '../data.dart';
import '../issue.dart';
import '../issue_kind.dart';
import '../issue_path.dart';
import '../issues.dart';
import '../rules/object_rule.dart';
import '../rules/rule_support.dart';
import '../schema.dart';
import 'filters.dart';
import 'page_reader.dart';
import 'paging.dart';
import 'request_parts.dart';

part 'request_reader.dart';
part 'request_describer.dart';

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

  /// Reads the body with [schema]. If there is no body, the issue is `Required` at `/body`.
  ///
  /// A JSON or CBOR body uses `Coercion.strict`. A body with only texts, for example a form, uses
  /// `Coercion.fromText`.
  Field<T> body<T>(Schema<T> schema);

  /// Reads the body with [schema]. If there is no body, the field is [fallback]. Use it with `BodyRule.optional`.
  Field<T> bodyOr<T>(Schema<T> schema, T fallback);

  /// Reads the query parameters `limit`, `sort` and `cursor` with [paging].
  ///
  /// If `limit` is not there, the limit is `Paging.limit`. A limit larger than `Paging.maxLimit` is `TooLarge` at
  /// `/query/limit`: the reader does not make it smaller. A sort key that is not in `Paging.sorts` is `NotOneOf`,
  /// and a field that occurs two times is `DuplicateItem`. This method does not examine the cursor.
  Field<PageRequest<S>> page<S extends Enum>(Paging<S> paging);

  /// Reads the query parameters `filter[field]` and `filter[field][op]` with [filters].
  ///
  /// The issues have the pointer `/query/filter/field/op`, for example `/query/filter/price/gte`.
  Field<T> filters<T>(FilterSet<T> filters);

  /// Gives a `Fail` with all issues, or a `Pass` with the value that [construct] makes.
  ///
  /// The reader calls [construct] only if there are no issues.
  Checked<T> build<T>(T Function() construct);
}

/// The incoming contract of a whole request. One contract for each endpoint reads the path, the query, the headers,
/// the cookies and the body, so all issues come back in one response.
///
/// ```dart
/// static const contract = RequestContract<IncomingGetProduct>(name: 'IncomingGetProduct', read: _read);
/// ```
final class RequestContract<I> {
  /// Makes the contract [name] with the [read] function, and the [toRequest] function for a client.
  ///
  /// The [body] rule tells if the request can have a body. The default is [BodyRule.none]. If [strictQuery] is
  /// `true`, each query parameter that [read] does not read is an issue.
  const RequestContract({
    required this.name,
    required RequestBuilder<I> read,
    this.body = BodyRule.none,
    this.strictQuery = false,
    ClientRequestParts Function(I value)? toRequest,
  }) : _read = read,
       _toRequest = toRequest,
       _bodyContract = null,
       upgradedFrom = null;

  /// Makes the contract [name] of a request that has only a body: the [contract] reads and writes the body.
  ///
  /// The request has no path value, no query, no header and no cookie that the handler reads. The body is
  /// required. Use this form for a create endpoint, with the contract that `@IncomingBody` writes:
  ///
  /// ```dart
  /// const incomingCreateNote = RequestContract.body(IncomingNoteBody.contract, name: 'IncomingCreateNote');
  /// ```
  ///
  /// The value of the request is the value of the body.
  const RequestContract.body(Contract<I> contract, {required this.name})
    : _read = null,
      _toRequest = null,
      _bodyContract = contract,
      body = BodyRule.required,
      strictQuery = false,
      upgradedFrom = null;

  RequestContract._upgraded(
    this.name,
    RequestBuilder<I> read,
    this.body, {
    required this.strictQuery,
    required RequestContract<Object?> this.upgradedFrom,
  }) : _read = read,
       _toRequest = null,
       _bodyContract = null;

  final RequestBuilder<I>? _read;

  final ClientRequestParts Function(I value)? _toRequest;

  final Contract<I>? _bodyContract;

  /// The name of the contract, for example `IncomingGetProduct`.
  final String name;

  /// Reads a request on the server.
  RequestBuilder<I> get read => _read ?? _readBody;

  /// What the contract permits for the body.
  final BodyRule body;

  /// If `true`, each query parameter that [read] does not read is an `UnknownField`, with a `DidYouMean` hint.
  ///
  /// The reader adds the issues in `build`. The description of the query then has `strict: true`.
  final bool strictQuery;

  /// Makes the parts of a request on a client, or `null` if the contract is for the server only.
  ClientRequestParts Function(I value)? get toRequest => _bodyContract == null ? _toRequest : _bodyRequest;

  // The two functions of a contract of `RequestContract.body`. The other constructors do not use them.
  Checked<I> _readBody(RequestReader r) {
    if (_bodyContract case final contract?) {
      final value = r.body<I>(contract.schema);
      return r.build(() => value.value);
    }
    return Fail(Issues.single(Unexpected(StateError('The request contract $name has no read function.'))));
  }

  ClientRequestParts _bodyRequest(I value) => .new(body: _bodyContract?.toData(value));

  /// Reads [parts] with [read]. The issues of all parts come back in one `Fail`.
  ///
  /// The [body] rule applies first. If the rule is [BodyRule.none], a body is an `UnknownField` at `/body`. If the
  /// rule is [BodyRule.required], no body is `Required` at `/body`.
  ///
  /// If [read] throws, the result is an `Unexpected` issue. This method does not throw.
  Checked<I> parse(RequestParts parts, {ContractPolicy policy = const ContractPolicy()}) {
    try {
      return read(_Reader(parts, policy, body, strictQuery: strictQuery));
    } on Object catch (error, stackTrace) {
      return Fail(Issues.single(Unexpected(error, stackTrace)));
    }
  }

  /// Returns the description of the request, with a child for each part that [read] reads.
  ///
  /// The [read] function runs once with a reader that records the reads and parses nothing. The parts are `path`,
  /// `query`, `headers`, `cookies` and `body`, and a part without reads is not in the description:
  ///
  /// - Each part except `body` is an object with a child for each parameter, in the sequence of the reads.
  /// - The constraint `required` of the `path` lists all path parameters.
  /// - A parameter with a fallback has `default`, if the fallback is Data.
  /// - The `query` has `strict: true` if [strictQuery] is `true`.
  /// - The constraint `body` of the request is the name of the [body] rule.
  ///
  /// The description is the same on each run, so a contract snapshot can compare it.
  SchemaDescription describe() => SchemaDescription(
    'request',
    name: name,
    constraints: {'body': body.name},
    children: _partsOf(_readAll(), strictQuery: strictQuery),
  );

  /// Runs [read] on a describer, and gives the describer with the reads.
  _Describer _readAll() {
    final reader = _Describer();
    try {
      read(reader);
    } on Object {
      // A read function can read a value before `build`. The reads until then are in the description.
    }
    return reader;
  }

  /// Gives the description of each part of the request that the [reader] read.
  static Map<String, SchemaDescription> _partsOf(_Describer reader, {required bool strictQuery}) => {
    if (reader.paths.isNotEmpty)
      'path': SchemaDescription(
        'object',
        constraints: {
          'required': [...reader.paths.keys],
        },
        children: reader.paths,
      ),
    if (reader.queries.isNotEmpty)
      'query': SchemaDescription(
        'object',
        constraints: {if (strictQuery) 'strict': true},
        children: reader.queries,
      ),
    if (reader.headers.isNotEmpty) 'headers': SchemaDescription('object', children: reader.headers),
    if (reader.cookies.isNotEmpty) 'cookies': SchemaDescription('object', children: reader.cookies),
    'body': ?reader.bodyDescription,
  };

  /// The contract that reads the request in its wire shape, if this contract comes from [upgrade]. Otherwise `null`.
  ///
  /// A client sends the request in this shape.
  final RequestContract<Object?>? upgradedFrom;

  /// Gives a contract that reads the request with this contract, and then changes the value with [upgrade].
  ///
  /// Use it for a route of an old API version. The handler gets the value of the current version, but the client
  /// sends the old shape. The name, the body rule and the description stay the same as in this contract.
  ///
  /// ```dart
  /// incoming: IncomingCreateProductV1.contract.upgrade(
  ///   (v1) => IncomingCreateProduct(sku: v1.sku, title: v1.name, subtitle: null),
  /// ),
  /// ```
  ///
  /// The engine calls [upgrade] only after a parse with no issues. Thus each issue refers to the old shape. The
  /// result has no `toRequest`. A client uses [upgradedFrom].
  RequestContract<J> upgrade<J>(J Function(I value) upgrade) =>
      ._upgraded(name, (r) => read(r).map(upgrade), body, strictQuery: strictQuery, upgradedFrom: this);

  @override
  String toString() => upgradedFrom == null ? 'RequestContract($name)' : 'RequestContract($name, upgraded)';
}
