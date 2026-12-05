import 'dart:async';
import 'dart:convert' hide JsonCodec;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/fake_handler.dart';

Checked<String> readNothing(RequestReader r) => r.build(() => '');

/// A body that gives [first], then stops for [pause], then gives [rest].
Stream<List<int>> stalled(String first, Duration pause, [String rest = '']) async* {
  yield utf8.encode(first);
  await Future<void>.delayed(pause);
  if (rest.isNotEmpty) yield utf8.encode(rest);
}

Route<Object?, String> route(String name, {Timeouts timeouts = .none}) => .of(
  Endpoint(
    name: name,
    method: HttpMethod.post,
    path: '/${name.toLowerCase()}',
    incoming: const RequestContract<String>(name: 'IncomingNote', read: readNothing, body: .required),
    authentication: .none,
    idempotency: const Idempotency.notApplicable(reason: 'test'),
    timeouts: timeouts,
    responses: const {},
  ),
  (String deps) => const FakeHandler<String>(),
);

/// An app with a `bodyIdle` of [short], and an endpoint `Uploads` with a `bodyIdle` of 5 seconds.
App<String, String> build(Duration short) => App.build<String, String>(
  routes: [
    route('Notes'),
    route('Uploads', timeouts: const Timeouts(bodyIdle: Duration(seconds: 5))),
  ],
  root: 'root',
  security: SecurityPolicy.strict(
    limits: RequestLimits.standard(timeouts: Timeouts(bodyIdle: short)),
  ),
  observability: const Observability(logs: LogPolicy(outputs: [])),
).valueOrNull!;

RawRequest post(String path, Stream<List<int>> body) => .new(
  method: HttpMethod.post,
  uri: Uri.parse(path),
  headers: Headers.of({'content-type': 'application/json'}),
  body: RequestBody.stream(body),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

Map<Object?, Object?> issueOf(RawResponse response) =>
    ((jsonDecode(utf8.decode(response.body.bytes!)) as Map)['issues'] as List).singleOrNull! as Map;

void main() {
  const short = Duration(milliseconds: 50);
  final app = build(short);

  group('RequestBody.bytes with an idle time', () {
    test('a pause longer than the idle time stops the read with RequestTimedOut', () async {
      final result = await RequestBody.stream(stalled('{"a":', const Duration(seconds: 5))).bytes(
        limit: 1024,
        idle: short,
      );
      expect(result.issuesOrNull?.singleOrNull?.kind, isA<RequestTimedOut>());
    });

    test('a stream that gives no chunk at all also stops', () async {
      final never = StreamController<List<int>>();
      addTearDown(never.close);
      final result = await RequestBody.stream(never.stream).bytes(limit: 1024, idle: short);
      expect(result.issuesOrNull?.singleOrNull?.code, 'cadence.request_timed_out');
    });

    test('pauses shorter than the idle time pass, and no idle time waits', () async {
      final quick = await RequestBody.stream(stalled('[1,', short, '2]')).bytes(limit: 1024, idle: short * 4);
      expect(utf8.decode(quick.valueOrNull!), '[1,2]');
      final open = await RequestBody.stream(stalled('[1,', short * 2, '2]')).bytes(limit: 1024);
      expect(utf8.decode(open.valueOrNull!), '[1,2]');
    });
  });

  group('the engine', () {
    test('a body that stops for longer than Timeouts.bodyIdle gives 408 with cadence.request_timed_out', () async {
      final watch = Stopwatch()..start();
      final handled = await app.handle(post('/notes', stalled('{"a":', const Duration(seconds: 5), '1}')));
      expect(handled.response.status, 408);
      expect(
        issueOf(handled.response),
        allOf(containsPair('code', 'cadence.request_timed_out'), containsPair('source', 'body')),
      );
      expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('the bodyIdle of an endpoint replaces the value of the app', () async {
      final handled = await app.handle(post('/uploads', stalled('{"a":', short * 3, '1}')));
      expect(handled.response.status, 204);
    });

    test('each endpoint with a body documents RequestTimedOut', () {
      expect(route('Notes').endpoint.impliedIssues, contains(RequestTimedOut.info));
    });
  });
}
