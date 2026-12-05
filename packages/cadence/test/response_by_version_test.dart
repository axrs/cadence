import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// The note in the version 1: one `text`.
final class NoteV1 {
  const NoteV1(this.text);
  final String text;

  static const contract = Contract<NoteV1>(name: 'NoteV1', schema: ObjectRule(_read), toData: _toData);

  static Checked<NoteV1> _read(ObjectReader f) {
    final text = f.required('text', const TextRule());
    return f.build(() => NoteV1(text.value));
  }

  static Object? _toData(NoteV1 note) => {'text': note.text};
}

/// The note from the version 2: a `title` and a `body`.
final class Note {
  const Note(this.title, this.body);
  final String title;
  final String body;

  static const contract = Contract<Note>(name: 'Note', schema: ObjectRule(_read), toData: _toData);

  static Checked<Note> _read(ObjectReader f) {
    final title = f.required('title', const TextRule());
    final body = f.required('body', const TextRule());
    return f.build(() => Note(title.value, body.value));
  }

  static Object? _toData(Note note) => {'title': note.title, 'body': note.body};
}

Checked<String> readNothing(RequestReader r) => r.build(() => '');

/// Gives the note in the shape of the version. If [wrong], gives the shape of the version 2 to each version.
final class NoteHandler extends ActionHandler<String> {
  const NoteHandler({this.wrong = false});

  final bool wrong;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    if (wrong) return Reply.ok(Note.contract.of(const Note('Hello', 'World')));
    return Reply.ok(
      ctx.version.select({
        const ApiVersion.major(1): () => NoteV1.contract.of(const NoteV1('Hello World')),
        const ApiVersion.major(2): () => Note.contract.of(const Note('Hello', 'World')),
      }),
    );
  }
}

const v1 = ApiVersion.major(1);
const v2 = ApiVersion.major(2);
const v3 = ApiVersion.major(3);

App<String, String> app({
  bool wrong = false,
  List<VersionSource> sources = const [VersionSource.path(), VersionSource.header('api-version')],
  SystemPolicy system = const SystemPolicy(),
}) => App.build<String, String>(
  routes: [
    Route.of(
      const Endpoint<String>.get(
        '/note',
        name: 'GetNote',
        incoming: RequestContract<String>(name: 'IncomingGetNote', read: readNothing),
        authentication: .none,
        responses: {
          200: ResponseSpec.byVersion([(v1, NoteV1.contract), (v2, Note.contract)]),
        },
      ),
      (_) => NoteHandler(wrong: wrong),
    ),
  ],
  root: 'root',
  work: const UnitOfWork.none(reason: 'no store'),
  system: system,
  versions: VersionPolicy(
    scheme: .major,
    sources: sources,
    versions: [
      for (final version in [v1, v2, v3]) VersionInfo(version, released: DateTime.utc(2026)),
    ],
  ),
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
).valueOrNull!;

Future<Handled> send(App<String, String> app, String path, {Headers headers = const Headers.empty()}) => app.handle(
  RawRequest(
    method: HttpMethod.get,
    uri: Uri.parse(path),
    headers: headers,
    body: RequestBody.empty(),
    meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
  ),
);

Object? bodyOf(Handled handled) => jsonDecode(utf8.decode(handled.response.body.bytes!));

void main() {
  test('each version gets the contract of its version', () async {
    final notes = app();
    expect(bodyOf(await send(notes, '/v1/note')), {'text': 'Hello World'});
    expect(bodyOf(await send(notes, '/v2/note')), {'title': 'Hello', 'body': 'World'});
  });

  test('a later version with no entry gets the contract of the latest entry before it', () async {
    final handled = await send(app(), '/v3/note');
    expect(handled.response.status, 200);
    expect(bodyOf(handled), {'title': 'Hello', 'body': 'World'});
  });

  test('a vendor media type gives the version, also with strictAccept', () async {
    for (final strict in [false, true]) {
      final notes = app(
        sources: const [VersionSource.vendorMediaType(vendor: 'shop')],
        system: SystemPolicy(strictAccept: strict),
      );
      final handled = await send(
        notes,
        '/note',
        headers: Headers.of({'accept': 'application/vnd.shop.v2+json'}),
      );
      expect(handled.response.status, 200, reason: 'strictAccept: $strict');
      expect(bodyOf(handled), {'title': 'Hello', 'body': 'World'});
    }
  });

  test('a payload with the contract of a different version gives 500 with contract_violation', () async {
    final notes = app(wrong: true);
    expect((await send(notes, '/v2/note')).response.status, 200);
    final handled = await send(notes, '/v1/note');
    expect(handled.response.status, 500);
    final step = handled.trace.steps.whereType<NodeVisited>().last;
    expect((step.node, step.answer), (Node.toContent, Answer.fail));
    final issue = step.issues!.single;
    expect(issue.kind.params, {'contract': 'NoteV1', 'direction': 'outgoing'});
    expect((issue.hint! as Because).reason, 'The response 200 of GetNote in the version 1 has the contract Note.');
  });
}
