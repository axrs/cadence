import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_doc_samples/concepts/request_flow.dart';
import 'package:test/test.dart';

/// A `GET` of [path] that accepts JSON.
RawRequest get(String path) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse(path),
  headers: Headers.of({'accept': 'application/json'}),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

void main() {
  final root = (notes: NoteStore({'nte_1': const Note('Buy milk')}));
  final app = buildNotesApp(root).valueOrNull!;
  const system = [
    'is_service_available: yes',
    'is_uri_too_long: no',
    'are_headers_too_large: no',
    'is_method_implemented: yes',
  ];
  const toHandle = [
    ...system,
    'route_matched: yes',
    'is_method_options: no',
    'is_method_trace: no',
    'is_method_allowed: yes',
    'is_authorized: skipped',
    'is_content_too_large: no',
    'is_content_type_accepted: skipped',
    'from_content: pass',
    'is_precondition_required: skipped',
    'is_forbidden: pass',
    'is_paid: pass',
    'has_accept: yes',
    'accept_matches: yes',
    'has_accept_language: no',
    'check_idempotency: skipped',
  ];

  test('a found note goes through each phase, and ends at to_content', () async {
    expect(await pathOf(app, get('/notes/nte_1')), [
      ...toHandle,
      'handle: pass',
      'is_done: yes',
      'see_other: no',
      'has_multiple_choices: no',
      'to_content: pass',
    ]);
  });

  test('a missing note ends at handle, and a path with no route ends at route_matched', () async {
    expect(await pathOf(app, get('/notes/nte_2')), [...toHandle, 'handle: fail']);
    expect(await pathOf(app, get('/notes')), [...system, 'route_matched: no']);
  });

  test('the interceptor adds Server-Timing, and the trace has its step', () async {
    final handled = await buildTimedNotesApp(root).valueOrNull!.handle(get('/notes/nte_1'));
    expect(handled.response.status, 200);
    expect(handled.response.headers.first('server-timing'), startsWith('app;dur='));
    expect(handled.trace.steps.whereType<InterceptorRan>().single.calledNext, isTrue);
  });
}
