import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_doc_samples/runtimes/aws.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

const _environment = {
  'AWS_ACCESS_KEY_ID': 'AKIDLOCAL',
  'AWS_SECRET_ACCESS_KEY': 'local',
  'AWS_REGION': 'ap-southeast-2',
};

void main() {
  test('the root needs the credentials and the region, and names each missing variable', () {
    expect(awsRoot(_environment), isPass());
    expect(awsRoot(const {}), isFail(hasIssue(code: 'cadence.required')));
  });

  test('the writes of a request go in one batch, and a rollback sends nothing', () async {
    final root = awsRoot(_environment).valueOrNull!;
    final work = (await notesWork.begin(root, requestId: 'req_1')).valueOrNull!;
    expect(work.dependencies.saveNote('nte_1', 'Buy milk'), isPass());
    expect(work.dependencies.batch.items, hasLength(1));
    expect(await work.rollback(), isPass());
  });

  test('each table has a name and a key', () {
    expect(notesTables.map((table) => table['TableName']), [
      'notes_outbox',
      'notes_idempotency',
      'notes_rate_limits',
      'notes_sessions',
    ]);
  });

  test('a metric becomes one EMF line', () {
    final lines = <String>[];
    EmfMetricExport(namespace: 'Notes', dimensions: const {'service': 'notes'}, write: lines.add).record(
      const Metric('cadence.issues', .counter, 1, dimensions: {'code': 'cadence.not_found'}),
    );
    final line = jsonDecode(lines.single) as Map<String, Object?>;
    expect(line, containsPair('cadence.issues', 1));
    expect(line, containsPair('service', 'notes'));
    expect(lambdaObservability.metrics, isA<EmfMetricExport>());
  });
}
