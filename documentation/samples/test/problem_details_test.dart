import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/clients/notes_client.dart';
import 'package:cadence_doc_samples/clients/notes_contracts.dart';
import 'package:cadence_doc_samples/guides/problem_details.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:cadence_treble_test/cadence_treble_test.dart';
import 'package:test/test.dart';
import 'package:treble/mock.dart';
import 'package:treble/treble.dart' as treble;

void main() {
  test(
    'fieldErrors puts the text of each kind at its pointer, also for a code that the client does not know',
    () async {
      final wire = MkWire();
      final client = notesClient(Uri.parse('https://notes.test'), wire);
      wire.next(
        CadenceAnswer.problem(422, [
          Issue(
            const TooLarge(Bound(measure: .length, limit: 40, inclusive: true)),
            at: IssuePath.body / 'text',
          ),
          Issue(const Required(), at: IssuePath.body / 'tags'),
          Issue(const Conflict(reason: 'locked')),
        ]),
      );
      final result = await fetchNote(client, const IncomingFetchNote('nte_1'));
      final problem = (result as treble.Ok<Object?>).value! as ProblemResponse;
      expect(fieldErrors(problem), {
        '/body/text': ['Use at most 40 characters.'],
        '/body/tags': ['Fill in this field.'],
        '': ['The value is not correct.'],
      });
      expect(
        textOf(UnknownIssue('notes.new_code', const {}, status: 422)),
        'The server refused the value (notes.new_code).',
      );
    },
  );
}
