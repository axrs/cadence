import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

void main() {
  final data = OperationStatus.toData(OperationStatus.pending('op_1', 'ExportOrders', DateTime.utc(2026)));

  test('a location that is not a URI gives InvalidFormat at /location, not Unexpected', () {
    final issue = OperationStatus.contract.parse({...data, 'location': 'http://[::1'}).issuesOrNull!.single;
    expect((issue.kind, issue.at.pointer), (const InvalidFormat(.uri), '/location'));
  });

  test('a relative location is a URI reference', () {
    final status = OperationStatus.contract.parse({...data, 'location': '/exports/1'}).valueOrNull!;
    expect(status.location, Uri.parse('/exports/1'));
  });
}
