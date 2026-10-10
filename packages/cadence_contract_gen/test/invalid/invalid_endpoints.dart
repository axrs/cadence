// Endpoints that the generator of client results refuses. Each problem goes into the errors.
import 'package:cadence_contract/cadence_contract.dart';

Checked<String> _read(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id());
}

const _incoming = RequestContract<String>(name: 'IncomingId', read: _read);

/// The name of the endpoint is not a Dart class name.
const badName = Endpoint<String>.get(
  '/a/:id',
  name: 'get-a',
  incoming: _incoming,
  authentication: Authentication.none,
  responses: {204: ResponseSpec.empty()},
);

/// The name of a status is used two times, and a header gives no field name.
const badStatuses = Endpoint<String>.get(
  '/b/:id',
  name: 'GetB',
  incoming: _incoming,
  authentication: Authentication.none,
  responses: {
    200: ResponseSpec.empty(name: 'Same'),
    204: ResponseSpec.empty(name: 'Same'),
    206: ResponseSpec.empty(headers: {'meta'}),
  },
);
