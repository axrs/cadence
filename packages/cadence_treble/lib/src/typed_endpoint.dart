/// A typed call to an `Endpoint`, with one result type for each documented status.
library;

import 'package:cadence/cadence.dart' as cadence;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:treble/treble.dart' as treble;

import 'cadence_client.dart';
import 'endpoint_client.dart';
import 'endpoint_response.dart';

/// Makes the value of [R] for the body of one status. Gives `null` if a declared header is missing.
///
/// The [body] is the value that the contract of the status gave, or `null` for a status with no body.
typedef StatusMapper<R> = R? Function(Object? body, ResponseMeta meta);

/// Makes a typed call to an `Endpoint`.
extension TypedEndpointOf<I> on Endpoint<I> {
  /// Gives the typed call that changes each documented status into a value of [R].
  ///
  /// The [on] map has one function for each status of less than 400. The [problem] function makes the value
  /// of [R] for each status of 400 or more. The generator writes these calls for each endpoint. Without the
  /// generator, write a small sealed type:
  ///
  /// ```dart
  /// final createRefundTyped = createRefund.typed<RefundResult>(
  ///   on: {201: (body, meta) => RefundCreated(body! as OutgoingRefund), 202: (body, meta) => RefundPending(body! as OutgoingRefund)},
  ///   problem: RefundProblem.new,
  /// );
  /// ```
  TypedEndpoint<I, R> typed<R>({required Map<int, StatusMapper<R>> on, required R Function(ProblemResponse) problem}) =>
      TypedEndpoint._(this, Map.unmodifiable(on), problem);
}

/// An `Endpoint` with a function for each status, made with `typed`.
final class TypedEndpoint<I, R> {
  const TypedEndpoint._(this.endpoint, this.on, this.problem);

  /// The endpoint.
  final Endpoint<I> endpoint;

  /// The function for each status of less than 400.
  final Map<int, StatusMapper<R>> on;

  /// The function for each status of 400 or more.
  final R Function(ProblemResponse problem) problem;

  /// The documented statuses of less than 400 that have no function in [on]. An empty list is correct.
  ///
  /// Examine this list in a test of the client. A response with such a status gives an `UnexpectedResponse`.
  List<int> get unmapped => [
    for (final MapEntry(key: status, value: spec) in endpoint.responses.entries)
      if (status < 400 && !spec.isProblem && !on.containsKey(status)) status,
  ];

  /// Sends [incoming] as `endpoint.call` does, and changes the response into a value of [R].
  ///
  /// A status with no function in [on], or a missing declared header, gives an `Err` with `UnexpectedResponse`.
  /// This method does not throw.
  Future<treble.Result<R>> call(
    CadenceClient client,
    I incoming, {
    String? ifMatch,
    String? ifNoneMatch,
    String? accept,
    cadence.Codec? codec,
    String? idempotencyKey,
  }) async {
    final result = await endpoint.call(
      client,
      incoming,
      ifMatch: ifMatch,
      ifNoneMatch: ifNoneMatch,
      accept: accept,
      codec: codec,
      idempotencyKey: idempotencyKey,
    );
    final EndpointResponse response;
    switch (result) {
      case treble.Err(:final failure):
        return treble.Err(failure);
      case treble.Ok(:final value):
        response = value;
    }
    if (response case final ProblemResponse failed) return treble.Ok(problem(failed));
    final mapper = on[response.status];
    if (mapper == null) return _unexpected(response.status, 'The status ${response.status} has no typed result.');
    final body = response is Answered<Object?> ? response.body : null;
    final R? value;
    try {
      value = mapper(body, response.meta);
    } on Object catch (error) {
      return treble.Err(treble.UnexpectedFailure('The function for ${response.status} threw.', cause: error));
    }
    if (value == null) return _unexpected(response.status, 'A declared header of ${response.status} is missing.');
    return treble.Ok(value);
  }

  treble.Result<R> _unexpected(int status, String message) =>
      treble.Err(UnexpectedResponse(message, endpoint: endpoint.name, status: status));

  @override
  String toString() => 'TypedEndpoint(${endpoint.name}, ${on.keys.toList()})';
}
