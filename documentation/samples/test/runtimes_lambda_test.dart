import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_doc_samples/guides/streaming.dart';
import 'package:cadence_doc_samples/runtimes/lambda.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cadence_lambda_test/cadence_lambda_test.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  // #docregion test
  test('each event format goes through the loop to the same app', () async {
    final api = MkRuntimeApi()
      ..enqueue(await MkEvents.apiGatewayV2(MkRequest.get('/notes/nte_1'), routeKey: 'GET /notes/{noteId}'))
      ..enqueue(await MkEvents.apiGatewayV1(MkRequest.get('/notes/nte_1')))
      ..enqueue(await MkEvents.alb(MkRequest.get('/notes/nte_9')));
    await serveNotes(LambdaRuntime(api));

    expect(api.takeResponse(), isPass(containsPair('statusCode', 200)));
    expect(api.takeResponse(), isPass(containsPair('statusCode', 200)));
    expect(api.takeResponse(), isPass(containsPair('statusCode', 404)), reason: 'a 404 is a response, not an error');
  });

  test('an event that no format knows goes to the error path of the invocation', () async {
    final api = MkRuntimeApi()..enqueue({'source': 'aws.events'});
    await serveNotes(LambdaRuntime(api));
    expect(api.log, contains('POST /invocation/request-1/error'));
  });

  test('a function for one route reports an unknown route at init', () async {
    final api = MkRuntimeApi()..enqueue(await MkEvents.apiGatewayV2(MkRequest.get('/notes/nte_1')));
    await serveOneRoute(LambdaRuntime(api), {'CADENCE_ROUTE': 'DeleteNote'});
    expect(api.log, contains('POST /init/error'));
  });
  // #enddocregion test

  // #docregion stream-test
  test('a streamed response starts with the prelude, then 8 null bytes, then the body', () async {
    final api = MkRuntimeApi()..enqueue(await MkEvents.functionUrl(MkRequest.get('/notes:export')));
    await serveExports(LambdaRuntime(api), const _Feed([Note('Buy milk'), Note('Call Bo')]));

    final stream = api.takeStream().valueOrNull!;
    expect(stream.contentType, httpIntegrationResponseType);
    final split = _indexOfNulls(stream.bytes);
    expect(jsonDecode(utf8.decode(stream.bytes.sublist(0, split))), containsPair('statusCode', 200));
    expect(utf8.decode(stream.bytes.sublist(split + 8)), allOf(contains('Buy milk'), contains('Call Bo')));
  });
  // #enddocregion stream-test

  test('an outbound call ends before the deadline of the invocation', () {
    final soon = DateTime.now().add(const Duration(seconds: 2));
    final later = DateTime.now().add(const Duration(minutes: 5));
    expect(ratesTimeouts(_ctx(soon)).request, lessThanOrEqualTo(const Duration(milliseconds: 1750)));
    expect(ratesTimeouts(_ctx(later)).request, const Duration(seconds: 10));
  });
}

RequestContext _ctx(DateTime deadline) =>
    RequestContext(requestId: const RequestId('req_1'), endpoint: getNote, deadline: deadline);

int _indexOfNulls(List<int> bytes) {
  for (var i = 0; i + 8 <= bytes.length; i++) {
    if (bytes.sublist(i, i + 8).every((byte) => byte == 0)) return i;
  }
  return -1;
}

final class _Feed implements NoteFeed {
  const _Feed(this.notes);

  final List<Note> notes;

  @override
  Stream<Checked<Note>> all() => Stream.fromIterable([for (final note in notes) Pass(note)]);
}
