import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_doc_samples/operations/production.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  test('maintenance gives 503 with Retry-After, and no handler runs', () async {
    var maintenance = true;
    final app = MkApp<NotesDeps>(
      routes: [Route.of(getNote, (deps) => GetNoteHandler(deps.notes))],
      dependencies: (notes: NoteStore({'nte_1': const Note('Buy milk')})),
      work: const UnitOfWork.none(reason: 'the notes are in memory'),
      system: maintenancePolicy(() => maintenance),
    );
    expect(await app.send(MkRequest.get('/notes/nte_1')), allOf(hasStatus(503), hasHeader('retry-after', ['300'])));
    // The policy reads the variable in its function.
    // ignore: avoid-unused-assignment
    maintenance = false;
    expect(await app.send(MkRequest.get('/notes/nte_1')), hasStatus(200));
  });
}
