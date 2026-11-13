// The fixtures of `unsafe_methods_declare_idempotency`.
//
// A comment `expect_lint: <rule>` tells that the rule finds the next line.
import 'package:cadence_contract/cadence_contract.dart';

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

const _incoming = RequestContract<String>(name: 'IncomingNote', read: _readId);
const _responses = {204: ResponseSpec.empty()};

const created = Endpoint<String>.post(
  '/notes/:id',
  name: 'CreateNote',
  incoming: _incoming,
  responses: _responses,
  authentication: .none,
  idempotency: Idempotency.required(),
);

const searched = Endpoint<String>.post(
  '/notes/:id/search',
  name: 'SearchNotes',
  incoming: _incoming,
  responses: _responses,
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'a query'),
);

const patched = Endpoint<String>.patch(
  '/notes/:id',
  name: 'PatchNote',
  incoming: _incoming,
  responses: _responses,
  authentication: .none,
  // expect_lint: unsafe_methods_declare_idempotency
  idempotency: .none,
);

const general = Endpoint<String>(
  name: 'PostNote',
  method: HttpMethod.post,
  path: '/notes/:id/post',
  incoming: _incoming,
  responses: _responses,
  authentication: .none,
  idempotency: Idempotency.optional(),
);

// expect_lint: unsafe_methods_declare_idempotency
const undeclared = Endpoint<String>(
  name: 'UndeclaredNote',
  method: HttpMethod.patch,
  path: '/notes/:id/undeclared',
  incoming: _incoming,
  responses: _responses,
  authentication: .none,
);

// A safe method does not declare idempotency.
const read = Endpoint<String>(
  name: 'ReadNote',
  method: HttpMethod.get,
  path: '/notes/:id/read',
  incoming: _incoming,
  responses: _responses,
  authentication: .none,
);

const put = Endpoint<String>.put(
  '/notes/:id',
  name: 'PutNote',
  incoming: _incoming,
  responses: _responses,
  authentication: .none,
);

String _late() => 'LateNote';

final routes = [
  // expect_lint: unsafe_methods_declare_idempotency
  Endpoint<String>(
    name: _late(),
    method: HttpMethod.post,
    path: '/notes/:id/late',
    incoming: _incoming,
    responses: _responses,
    authentication: .none,
  ),
];

// A dot shorthand is an endpoint too.
const List<Endpoint<String>> shorthands = [
  .post(
    '/notes/:id/short',
    name: 'ShortPost',
    incoming: _incoming,
    responses: _responses,
    authentication: .none,
    // expect_lint: unsafe_methods_declare_idempotency
    idempotency: .none,
  ),
  // expect_lint: unsafe_methods_declare_idempotency
  .new(
    name: 'ShortNew',
    method: HttpMethod.post,
    path: '/notes/:id/new',
    incoming: _incoming,
    responses: _responses,
    authentication: .none,
  ),
  .new(
    name: 'ShortGet',
    method: HttpMethod.get,
    path: '/notes/:id/get',
    incoming: _incoming,
    responses: _responses,
    authentication: .none,
  ),
];
