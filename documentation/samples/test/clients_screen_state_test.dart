import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/clients/notes_client.dart';
import 'package:cadence_doc_samples/clients/notes_contracts.dart';
import 'package:cadence_doc_samples/clients/screen_state.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart' show Note;
import 'package:cadence_treble/cadence_treble.dart';
import 'package:cadence_treble_test/cadence_treble_test.dart';
import 'package:test/test.dart';
import 'package:treble/mock.dart';
import 'package:treble/treble.dart' as treble;

/// An endpoint with each kind of success: a body, accepted, and no content.
const _export = Endpoint<IncomingFetchNote>.get(
  '/notes/:noteId/export',
  name: 'ExportNote',
  incoming: IncomingFetchNote.contract,
  authentication: .none,
  responses: {200: ResponseSpec.of(Note.contract), 202: ResponseSpec.empty(), 204: ResponseSpec.empty()},
);

void main() {
  // #docregion test
  late MkWire wire;
  late CadenceClient client;

  setUp(() {
    wire = MkWire();
    client = CadenceClient(
      api: treble.Api(base: Uri.parse('https://notes.test'), wire: wire),
      issues: notesIssues,
      retry: const ClientRetry.none(),
    );
  });

  Future<ScreenState> answer(MkAnswer answer) async {
    wire.next(answer);
    return stateOf(await _export(client, const IncomingFetchNote('nte_1')));
  }

  Future<ScreenState> problem(int status, IssueKind kind, {IssuePath at = .root}) =>
      answer(CadenceAnswer.problem(status, [Issue(kind, at: at)]));

  test('each success has its state', () async {
    expect(await answer(CadenceAnswer.of(200, Note.contract, const Note('Buy milk'))), isA<Shown>());
    expect(await answer(MkAnswer(status: 202)), isA<Pending>());
    expect(await answer(MkAnswer(status: 204)), isA<Unchanged>());
  });

  test('each problem has its state', () async {
    final fix = await problem(409, const TextTaken('Buy milk'), at: IssuePath.body / 'text');
    expect(fix, isA<FixInput>().having((s) => s.fields.keys, 'fields', ['/body/text']));
    final input = await problem(422, const Required(), at: IssuePath.body / 'text');
    expect(input, isA<FixInput>().having((s) => s.fields.keys, 'fields', ['/body/text']));
    expect(await problem(402, const PaymentRequired(feature: 'export')), isA<Upgrade>());
    expect(await problem(404, const NotFound('note', id: 'nte_1')), isA<Missing>());
    expect(await problem(413, const PayloadTooLarge(1024)), isA<BodyTooLarge>().having((s) => s.limit, 'limit', 1024));
    expect(await problem(412, const PreconditionFailed('if-match')), isA<Reload>());
  });

  test('a status that the endpoint does not document is a failure, not a crash', () async {
    expect(await answer(MkAnswer(status: 201)), isA<Failed>());
  });
  // #enddocregion test
}
