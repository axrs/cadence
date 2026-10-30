import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/guides/security.dart';
import 'package:cadence_doc_samples/guides/shared_service.dart';
import 'package:test/test.dart';

void main() {
  final limits = SharedService.security.limits;

  test('a time that the endpoint does not set comes from the service', () {
    expect(
      limits.timeoutsOf(addNote),
      const Timeouts(request: Duration(seconds: 5), bodyIdle: Duration(seconds: 5), write: Duration(seconds: 10)),
    );
  });

  test('the import has more time, and uses the write time of the service', () {
    expect(
      limits.timeoutsOf(SharedService.importNotes),
      const Timeouts(request: Duration(minutes: 2), bodyIdle: Duration(seconds: 30), write: Duration(seconds: 10)),
    );
  });
}
