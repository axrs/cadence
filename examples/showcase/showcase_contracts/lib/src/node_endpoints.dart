/// The endpoints of the terminal nodes of the decision diagram. Each path names its node.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'messages.dart';

Checked<void> _readNothing(RequestReader r) => r.build(() {});

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

Checked<IncomingNote> _readNote(RequestReader r) {
  final note = r.body(IncomingNote.rule);
  return r.build(() => note.value);
}

const _nothing = RequestContract<void>(name: 'IncomingNothing', read: _readNothing);
const _id = RequestContract<String>(name: 'IncomingId', read: _readId);
const _message = {200: ResponseSpec.of(OutgoingMessage.contract)};
const _notApplicable = Idempotency.notApplicable(reason: 'the showcase changes no data');

/// `to_content`: `200` with a message.
const getOk = Endpoint<void>.get(
  '/nodes/ok',
  name: 'GetOk',
  incoming: _nothing,
  authentication: .none,
  responses: _message,
);

/// `create`: `201` with a `Location`.
const postCreated = Endpoint<void>.post(
  '/nodes/created',
  name: 'PostCreated',
  incoming: _nothing,
  authentication: .none,
  idempotency: _notApplicable,
  responses: {201: ResponseSpec.empty()},
);

/// `to_content` with no body: `204`.
const deleteNoContent = Endpoint<void>.delete(
  '/nodes/no-content',
  name: 'DeleteNoContent',
  incoming: _nothing,
  authentication: .none,
  responses: {204: ResponseSpec.empty()},
);

/// `is_done`: `202` with a monitor.
const postAccepted = Endpoint<void>.post(
  '/nodes/accepted',
  name: 'PostAccepted',
  incoming: _nothing,
  authentication: .none,
  idempotency: _notApplicable,
  responses: {202: ResponseSpec.empty()},
);

/// `see_other`: `303`.
const postSeeOther = Endpoint<void>.post(
  '/nodes/see-other',
  name: 'PostSeeOther',
  incoming: _nothing,
  authentication: .none,
  idempotency: _notApplicable,
  responses: {303: ResponseSpec.empty()},
);

/// `has_multiple_choices`: `300`.
const getMultipleChoices = Endpoint<void>.get(
  '/nodes/multiple-choices',
  name: 'GetMultipleChoices',
  incoming: _nothing,
  authentication: .none,
  responses: {300: ResponseSpec.empty()},
);

/// The RETRIEVE and the PRECONDITION nodes. The id tells the resource:
///
/// - `here` is there, with an entity tag and a date of change.
/// - `gone` was deleted: `410`.
/// - `moved` moved for good: `301`. `away` moved for a time: `307`.
/// - Each other id is missing: `404`.
const getResource = Endpoint<String>.get(
  '/nodes/resources/:id',
  name: 'GetResource',
  incoming: _id,
  authentication: .none,
  issues: {NotFound.info, Gone.info},
  responses: {..._message, 301: ResponseSpec.empty(), 307: ResponseSpec.empty()},
);

/// `PUT` of a resource: the request must have `If-Match` (`428`), and it must match (`412`).
const putResource = Endpoint<String>.put(
  '/nodes/resources/:id',
  name: 'PutResource',
  incoming: _id,
  authentication: .none,
  preconditions: .ifMatchRequired,
  issues: {NotFound.info},
  responses: {204: ResponseSpec.empty()},
);

/// `is_authorized`: the caller must sign in (`401`).
const getSignedIn = Endpoint<void>.get(
  '/nodes/signed-in',
  name: 'GetSignedIn',
  incoming: _nothing,
  authentication: .required,
  responses: _message,
);

/// `is_content_too_large` (`413`), `is_content_type_accepted` (`415`) and `from_content` (`400`, `422`).
const postBody = Endpoint<IncomingNote>.post(
  '/nodes/body',
  name: 'PostBody',
  incoming: RequestContract<IncomingNote>(name: 'IncomingPostBody', read: _readNote, body: .required),
  authentication: .none,
  idempotency: _notApplicable,
  maxBodyBytes: 64,
  responses: _message,
);

/// `is_forbidden`: the handler refuses each caller (`403`).
const getForbidden = Endpoint<void>.get(
  '/nodes/forbidden',
  name: 'GetForbidden',
  incoming: _nothing,
  authentication: .none,
  issues: {Forbidden.info},
  responses: _message,
);

/// `is_paid`: the handler asks for a plan (`402`).
const getPaymentRequired = Endpoint<void>.get(
  '/nodes/payment-required',
  name: 'GetPaymentRequired',
  incoming: _nothing,
  authentication: .none,
  issues: {PaymentRequired.info},
  responses: _message,
);

/// `process_has_conflict`: the handler gives `409`.
const postConflict = Endpoint<void>.post(
  '/nodes/conflict',
  name: 'PostConflict',
  incoming: _nothing,
  authentication: .none,
  idempotency: _notApplicable,
  issues: {Conflict.info},
  responses: {204: ResponseSpec.empty()},
);

/// The safety net: the handler throws, and the response is `500`.
const getFailure = Endpoint<void>.get(
  '/nodes/failure',
  name: 'GetFailure',
  incoming: _nothing,
  authentication: .none,
  responses: _message,
);

/// The deadline of the request: the handler is slower than the timeout (`504`).
const getTimeout = Endpoint<void>.get(
  '/nodes/timeout',
  name: 'GetTimeout',
  incoming: _nothing,
  authentication: .none,
  timeouts: Timeouts(request: Duration(milliseconds: 50)),
  responses: _message,
);

/// `has_dot_segments`: the route accepts a path parameter with a dot segment, for example `...`, because its route
/// has `Route.allowDotSegments`. Each other route refuses such a path with `400`.
const getForward = Endpoint<String>.get(
  '/nodes/forward/:id',
  name: 'GetForward',
  incoming: _id,
  authentication: .none,
  responses: _message,
);

/// Each endpoint of the terminal nodes.
const nodeEndpoints = <Endpoint<Object?>>[
  getOk,
  postCreated,
  deleteNoContent,
  postAccepted,
  postSeeOther,
  getMultipleChoices,
  getResource,
  putResource,
  getSignedIn,
  postBody,
  getForbidden,
  getPaymentRequired,
  postConflict,
  getFailure,
  getTimeout,
  getForward,
];
