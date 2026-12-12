import 'dart:convert';
import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/trace_command.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

/// The Data of a trace that stopped at `from_content`.
const _trace = {
  'requestId': 'req_1',
  'status': 422,
  'terminalNode': 'from_content',
  'endpoint': 'CreateProduct',
  'duration': 2500,
  'steps': [
    {'type': 'node', 'phase': 'system', 'node': 'is_service_available', 'answer': 'yes'},
    {
      'type': 'node',
      'phase': 'request',
      'node': 'from_content',
      'answer': 'fail',
      'issues': [
        {'code': 'cadence.required', 'pointer': '/body/sku'},
      ],
    },
    {'type': 'work', 'kind': 'rollback', 'workId': 'wrk_1'},
    {'type': 'note', 'key': 'explain', 'value': true},
  ],
};

/// A call to a dev server that does not answer.
// The fake has the same parameters as the real call.
// ignore: avoid-unused-parameters
Future<Checked<(int, String)>> _down(Uri url, {String? body}) async =>
    Fail(Issues.of(Issue(const Unavailable(), hint: const Because('refused'))));

void main() {
  late StringBuffer out;
  late StringBuffer err;
  late List<(Uri, String?)> calls;

  setUp(() {
    out = StringBuffer();
    err = StringBuffer();
    calls = [];
  });

  DevApi answer(int status, Object? data) => (url, {body}) async {
    calls.add((url, body));
    return Pass((status, jsonEncode(data)));
  };

  test('traceText writes a control character from the client as an escape', () {
    final text = traceText({
      'status': 422,
      'steps': [
        {
          'type': 'node',
          'node': 'from_content',
          'issues': [
            {'code': 'cadence.unknown_field', 'pointer': '/\u001b]52;c;eA==\u0007\u009b2J'},
          ],
        },
      ],
    });
    expect(text, contains(r'at /\u{1b}]52;c;eA==\u{7}\u{9b}2J'));
    expect(text, isNot(matches(RegExp('[\x00-\x09\x0B-\x1F\x7F-\x9F]'))));
  });

  test('traceText writes an outbound call in the settlement', () {
    final text = traceText({
      'status': 200,
      'steps': [
        {
          'type': 'outbound',
          'service': 'rates',
          'method': 'GET',
          'route': '/rates/{currency}',
          'status': 200,
          'took': 12500,
        },
        {'type': 'outbound', 'service': 'rates', 'method': 'GET', 'route': '/rates/{currency}'},
      ],
    });
    expect(text, contains('outbound rates GET /rates/{currency} 200 12.5 ms'));
    expect(text, contains('outbound rates GET /rates/{currency} no status -'));
  });

  test('parse reads the options of explain', () {
    final options = TraceOptions.tryParse('explain', [
      'post',
      '/products',
      '--token',
      't',
      '--header',
      'x-a: 1',
      '--url',
      'http://localhost:9000',
    ], environment: const {})!;
    expect((options.method, options.target, options.token), ('POST', '/products', 't'));
    expect(options.headers, [('x-a', '1')]);
    expect(options.server, Uri.parse('http://localhost:9000'));
  });

  test('parse reads the options of trace, and the port of the dev server from PORT', () {
    final traced = TraceOptions.tryParse('trace', ['req_1', '--json'], environment: const {'PORT': '8181'})!;
    expect((traced.requestId, traced.json, traced.server), ('req_1', true, Uri.parse('http://localhost:8181')));
  });

  test('parse uses the port 8080 if PORT is not a number', () {
    final badPort = TraceOptions.tryParse('trace', ['req_1'], environment: const {'PORT': 'abc'})!;
    expect(badPort.server, Uri.parse('http://localhost:8080'));
  });

  for (final (command, arguments) in [
    ('explain', ['GET']),
    ('explain', ['GET', '/', '--other']),
    ('explain', ['GET', '/', '--header', 'no colon']),
    ('trace', ['req_1', '--token', 't']),
    ('trace', <String>[]),
  ]) {
    test('parse refuses $command $arguments', () {
      expect(TraceOptions.tryParse(command, arguments, environment: const {}), isNull);
    });
  }

  group('explain of a request that a step stops', () {
    late int code;
    setUp(() async {
      final options = TraceOptions.tryParse('explain', ['POST', '/products', '--token', 't'], environment: const {})!;
      code = await explain(options, out: out, err: err, api: answer(200, {'status': 422, 'trace': _trace}));
    });

    test('sends the request to the dev server', () {
      final (url, body) = calls.single;
      expect(url, Uri.parse('http://localhost:8080/_cadence/api/explain'));
      expect(jsonDecode(body!), {
        'method': 'POST',
        'target': '/products',
        'headers': [
          {'name': 'authorization', 'value': 'Bearer t'},
        ],
      });
    });

    test('writes the trace, and gives 1', () {
      expect(code, exitProblem);
      expect(
        out.toString(),
        allOf(
          contains('A step stops the request before the handler.'),
          contains('422 at from_content · CreateProduct · 2.5 ms · request req_1'),
          contains('  cadence.required at /body/sku (from_content)'),
          contains('  work rollback wrk_1'),
        ),
      );
    });
  });

  test('explain gives 0 if the request gets to the handler, and sends the body file as JSON', () async {
    final dir = await Directory.systemTemp.createTemp('cadence_explain_');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/body.json')..writeAsStringSync('{"sku": "a"}');
    final options = TraceOptions.tryParse('explain', [
      'POST',
      '/products',
      '--body',
      file.path,
    ], environment: const {})!;
    final reached = {..._trace, 'status': 204, 'terminalNode': 'handle'};
    expect(await explain(options, out: out, err: err, api: answer(200, {'status': 204, 'trace': reached})), exitOk);
    final sent = jsonDecode(calls.single.$2!) as Map<String, Object?>;
    expect(sent['body'], '{"sku": "a"}');
    expect(sent['headers'], [
      {'name': 'content-type', 'value': 'application/json'},
    ]);
    expect(out.toString(), startsWith('The request gets to the handler.'));
  });

  test('with a namespace, trace reads the API of the dev server at /_<namespace>/api', () async {
    final options = TraceOptions.tryParse('trace', ['req_1'], environment: const {}, namespace: 'shop')!;
    expect(await trace(options, out: out, err: err, api: answer(200, _trace)), exitOk);
    expect(calls.single.$1.path, '/_shop/api/traces/req_1');
  });

  group('trace of req_1', () {
    final options = TraceOptions.tryParse('trace', ['req_1'], environment: const {})!;

    test('writes the kept trace', () async {
      expect(await trace(options, out: out, err: err, api: answer(200, _trace)), exitOk);
      expect(calls.single.$1.path, '/_cadence/api/traces/req_1');
      expect(out.toString(), contains('Path:\n  system       is_service_available'));
    });

    test('tells when the dev server has no trace', () async {
      expect(await trace(options, out: out, err: err, api: answer(404, {'title': 'Not Found'})), exitProblem);
      expect(err.toString(), contains('the dev server has no trace of the request req_1'));
    });

    test('tells when the dev server does not answer', () async {
      expect(await trace(options, out: out, err: err, api: _down), exitProblem);
      expect(err.toString(), contains('did not answer. Start it with cadence dev. refused'));
    });
  });

  test('runCli runs explain and trace without cadence.yaml, and a wrong option gives 64', () async {
    final dir = await Directory.systemTemp.createTemp('cadence_trace_');
    addTearDown(() => dir.delete(recursive: true));
    expect(
      await runCli(const ['trace', 'req_1'], directory: dir, out: out, err: err, api: answer(200, _trace)),
      exitOk,
    );
    expect(await runCli(const ['explain', 'GET'], directory: dir, out: out, err: err), exitUsage);
  });
}
