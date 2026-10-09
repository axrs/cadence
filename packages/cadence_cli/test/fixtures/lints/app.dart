// The code of an app with two problems that `cadence check` finds.
import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id());
}

const createNote = Endpoint<String>(
  name: 'CreateNote',
  method: HttpMethod.post,
  path: '/notes/:id',
  incoming: RequestContract<String>(name: 'IncomingNote', read: _readId),
  responses: {204: ResponseSpec.empty()},
  authentication: Authentication.none,
);

final class CreateNoteHandler extends ActionHandler<String> {
  const CreateNoteHandler();

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    if (incoming.isEmpty) throw ArgumentError.value(incoming);
    return const Reply.noContent();
  }
}
