// Endpoints that the generator of client results refuses. Each problem goes into the errors.
import 'package:cadence_contract/cadence_contract.dart';

Checked<String> _read(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

const _incoming = RequestContract<String>(name: 'IncomingId', read: _read);

/// The name of the endpoint is not a Dart class name.
const badName = Endpoint<String>.get(
  '/a/:id',
  name: 'get-a',
  incoming: _incoming,
  authentication: .none,
  responses: {204: ResponseSpec.empty()},
);

/// The name of a status is used two times, and a header gives no field name.
const badStatuses = Endpoint<String>.get(
  '/b/:id',
  name: 'GetB',
  incoming: _incoming,
  authentication: .none,
  responses: {
    200: ResponseSpec.empty(name: 'Same'),
    204: ResponseSpec.empty(name: 'Same'),
    206: ResponseSpec.empty(headers: {'meta'}),
  },
);

/// The name of a status is the same as the name of the class of an issue.
const badIssues = Endpoint<String>.get(
  '/c/:id',
  name: 'GetC',
  incoming: _incoming,
  authentication: .none,
  responses: {204: ResponseSpec.empty(name: 'GetCNotFound')},
  issues: {NotFound.info},
);
