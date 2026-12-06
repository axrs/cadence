/// The endpoints of the status resource of the long-running operations.
library;

import 'checked.dart';
import 'endpoint.dart';
import 'issue_kind.dart';
import 'operation_status.dart';
import 'request/request_contract.dart';
import 'request/request_parts.dart';
import 'rules/text_rule.dart';

/// The endpoints of the status resource of the operations. The routes of `Operations` in `cadence` serve them.
///
/// A client reads the status at the `Location` of a `202` until the state is finished.
abstract final class OperationEndpoints {
  /// `GET /operations/:operationId`: the status of an operation. The caller must be the caller that started it.
  static const get = Endpoint.get(
    '/operations/:operationId',
    name: 'GetOperation',
    incoming: RequestContract(name: 'IncomingOperationId', read: readId, toRequest: toRequest),
    authentication: .optional,
    issues: {NotFound.info},
    responses: {200: ResponseSpec.of(OperationStatus.contract)},
  );

  /// `DELETE /operations/:operationId`: cancels an operation that is not finished, and gives its status.
  ///
  /// If the operation is finished, the answer is `409` with `Conflict`.
  static const cancel = Endpoint.delete(
    '/operations/:operationId',
    name: 'CancelOperation',
    incoming: RequestContract(name: 'IncomingOperationId', read: readId, toRequest: toRequest),
    authentication: .optional,
    issues: {NotFound.info, Conflict.info},
    responses: {200: ResponseSpec.of(OperationStatus.contract)},
  );

  /// Gives the parts of the request for the operation [id], for a client.
  static ClientRequestParts toRequest(String id) => .new(path: {'operationId': id});

  /// Reads the id of the operation from the path.
  ///
  /// If the `operationId` of the path is empty, gives a `Fail` with the issue of the path.
  static Checked<String> readId(RequestReader r) {
    final id = r.path('operationId', const TextRule(minLength: 1));
    return r.build(() => id.value);
  }
}
