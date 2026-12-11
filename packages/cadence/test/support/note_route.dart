/// A route that reads no body, for the tests of the timeouts.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'fake_handler.dart';

/// Reads nothing from the request.
Checked<String> readNothing(RequestReader r) => r.build(() => '');

/// A `POST` route with the [name], that needs a body and has the [timeouts].
Route<Object?, String> route(String name, {Timeouts timeouts = .none}) => .of(
  Endpoint(
    name: name,
    method: HttpMethod.post,
    path: '/${name.toLowerCase()}',
    incoming: const RequestContract<String>(name: 'IncomingNote', read: readNothing, body: .required),
    authentication: .none,
    idempotency: const Idempotency.notApplicable(reason: 'test'),
    timeouts: timeouts,
    responses: const {},
  ),
  (String deps) => const FakeHandler<String>(),
);
