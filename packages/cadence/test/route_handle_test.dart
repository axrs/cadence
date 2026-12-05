import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule(pattern: r'^nte_', patternName: 'note_id'));
  return r.build(() => id.value);
}

const _deleteNote = Endpoint<String>(
  name: 'DeleteNote',
  method: HttpMethod.delete,
  path: '/notes/:id',
  incoming: RequestContract(name: 'IncomingDeleteNote', read: _readId),
  authentication: .none,
  responses: {},
);

/// The dependencies of the test: the ids that the function received.
final class _Deps {
  final List<String> deleted = [];
}

Future<Reply> _delete(String id, RequestContext ctx, _Deps deps) async {
  if (id == 'nte_missing') return Reply.fail(NotFound('note', id: id));
  deps.deleted.add(id);
  return const Reply.noContent();
}

/// A route with a top-level function is const.
const _route = Route<String, _Deps>.handle(_deleteNote, _delete);

RawRequest _request(String path) => RawRequest(
  method: HttpMethod.delete,
  uri: Uri.parse(path),
  headers: const Headers.empty(),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

void main() {
  late _Deps deps;
  late SimpleApp<_Deps> app;

  setUp(() {
    deps = _Deps();
    final Checked<SimpleApp<_Deps>> built = App.build(
      routes: const [_route],
      root: deps,
      work: const UnitOfWork.none(reason: 'the test has no store'),
    );
    app = built.valueOrNull!;
  });

  test('the function of the route gets the incoming value and the dependencies of the request', () async {
    final response = await app(_request('/notes/nte_1'));
    expect(response.status, 204);
    expect(deps.deleted, ['nte_1']);
  });

  test('a failure of the function is a problem, as for a handler class', () async {
    final response = await app(_request('/notes/nte_missing'));
    expect(response.status, 404);
    expect(deps.deleted, isEmpty);
  });

  test('the parse of the request runs before the function', () async {
    final response = await app(_request('/notes/abc'));
    expect(response.status, anyOf(400, 422));
    expect(deps.deleted, isEmpty);
  });

  test('create gives an action handler for each request', () {
    expect(_route.create(deps), isA<ActionHandler<String>>());
    expect(_route.toString(), 'Route(DeleteNote, DELETE /notes/{id})');
  });
}
