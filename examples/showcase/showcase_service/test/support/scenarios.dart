import 'package:cadence/cadence.dart';

/// One request of a scenario.
final class ScenarioStep {
  /// Makes the step.
  ///
  /// If [eventually] is `true`, the runner sends the request again until the response is the golden response, for
  /// at most two seconds. Use it for a state that changes after an earlier response, for example an effect.
  const ScenarioStep(
    this.method,
    this.path, {
    this.headers = const {},
    this.body,
    this.eventually = false,
  });

  /// The method.
  final HttpMethod method;

  /// The path and the query.
  final String path;

  /// The headers of the request.
  final Map<String, String> headers;

  /// The body as text, or `null` for no body.
  final String? body;

  /// Whether the runner sends the request again until it gets the golden response.
  final bool eventually;
}

/// A sequence of requests and their golden responses. Each runtime must give the same responses.
final class Scenario {
  /// Makes the scenario [name] with the [steps].
  const Scenario(this.name, this.steps) : keepsEscapes = false;

  /// Makes a scenario with one request.
  Scenario.one(
    this.name,
    HttpMethod method,
    String path, {
    Map<String, String> headers = const {},
    String? body,
    this.keepsEscapes = false,
  }) : steps = [ScenarioStep(method, path, headers: headers, body: body)];

  /// The name. It is the key of the golden responses.
  final String name;

  /// The requests, in sequence.
  final List<ScenarioStep> steps;

  /// Whether the scenario needs a runtime that keeps the escapes of the path, for example `%5C`.
  ///
  /// API Gateway v1 decodes the path before the function. Then `..%5C` becomes `..\`, and the URI removes the dot
  /// segment. The runner skips such a scenario on a runtime that decodes the path.
  final bool keepsEscapes;
}

const _json = {'content-type': 'application/json'};
const _user = {'authorization': 'Bearer usr_1'};
const _get = HttpMethod.get;
const _post = HttpMethod.post;
const _put = HttpMethod.put;

/// The scenarios of the showcase, in the sequence of the runs. One app serves each scenario of a run.
///
/// Each idempotency key is in one scenario only. No scenario calls `/conventions/limited`. The limit uses the IP
/// address of the client, and each runtime gives a different address. The route tests check the `429`.
final showcaseScenarios = <Scenario>[
  // The terminal nodes.
  Scenario.one('to_content 200', _get, '/nodes/ok'),
  Scenario.one('create 201', _post, '/nodes/created'),
  Scenario.one('no content 204', HttpMethod.delete, '/nodes/no-content'),
  Scenario.one('is_done 202', _post, '/nodes/accepted'),
  Scenario.one('see_other 303', _post, '/nodes/see-other'),
  Scenario.one('has_multiple_choices 300', _get, '/nodes/multiple-choices'),
  Scenario.one('resource found 200', _get, '/nodes/resources/here'),
  Scenario.one('missing 404', _get, '/nodes/resources/nothing'),
  Scenario.one('gone_permanently 410', _get, '/nodes/resources/gone'),
  Scenario.one('moved_permanently 301', _get, '/nodes/resources/moved'),
  Scenario.one('moved_temporarily 307', _get, '/nodes/resources/away'),
  Scenario.one('if_none_match 304', _get, '/nodes/resources/here', headers: {'if-none-match': '"here.1"'}),
  Scenario.one('if_match 412', _put, '/nodes/resources/here', headers: {'if-match': '"here.0"'}),
  Scenario.one('precondition required 428', _put, '/nodes/resources/here'),
  Scenario.one('if_match 204', _put, '/nodes/resources/here', headers: {'if-match': '"here.1"'}),
  Scenario.one('is_authorized 401', _get, '/nodes/signed-in'),
  Scenario.one('is_authorized wrong token 401', _get, '/nodes/signed-in', headers: {'authorization': 'Bearer x'}),
  Scenario.one('signed in 200', _get, '/nodes/signed-in', headers: _user),
  Scenario.one('body 200', _post, '/nodes/body', headers: _json, body: '{"title":"a note"}'),
  Scenario.one('is_content_too_large 413', _post, '/nodes/body', headers: _json, body: '{"title":"${'x' * 80}"}'),
  Scenario.one(
    'is_content_type_accepted 415',
    _post,
    '/nodes/body',
    headers: {'content-type': 'text/plain'},
    body: 'a',
  ),
  Scenario.one('from_content 400', _post, '/nodes/body', headers: _json, body: '{'),
  Scenario.one('from_content 422', _post, '/nodes/body', headers: _json, body: '{"title":"${'x' * 41}"}'),
  Scenario.one('is_forbidden 403', _get, '/nodes/forbidden'),
  Scenario.one('is_paid 402', _get, '/nodes/payment-required'),
  Scenario.one('conflict 409', _post, '/nodes/conflict'),
  Scenario.one('safety net 500', _get, '/nodes/failure'),
  Scenario.one('deadline 504', _get, '/nodes/timeout'),
  Scenario.one('route_matched 404', _get, '/nothing'),
  Scenario.one('is_method_allowed 405', HttpMethod.patch, '/nodes/ok'),
  Scenario.one('is_method_options 204', HttpMethod.options, '/nodes/ok'),
  Scenario.one('accept_matches 406', _get, '/nodes/ok', headers: {'accept': 'text/csv'}),
  // Dart removes `.` and `..` when it parses the URI, so these paths use `...` and `..%5C`.
  Scenario.one('has_dot_segments no route 400', _get, '/nodes/.../admin'),
  Scenario.one('has_dot_segments backslash 400', _get, '/nodes/..%5Cadmin', keepsEscapes: true),
  Scenario.one('has_dot_segments route 400', _get, '/nodes/resources/...'),
  Scenario.one('has_dot_segments allowed 200', _get, '/nodes/forward/...'),
  Scenario.one('has_dot_segments allowed backslash 200', _get, '/nodes/forward/..%5Cadmin', keepsEscapes: true),
  // The formats.
  Scenario.one('version default', _get, '/formats/version'),
  Scenario.one('version path v2', _get, '/v2/formats/version'),
  Scenario.one('version header 2', _get, '/formats/version', headers: {'api-version': '2'}),
  Scenario.one('version unknown 400', _get, '/formats/version', headers: {'api-version': '9'}),
  Scenario.one('codec cbor', _get, '/formats/codecs', headers: {'accept': 'application/cbor'}),
  Scenario.one(
    'cors preflight',
    HttpMethod.options,
    '/nodes/ok',
    headers: {
      'origin': 'https://app.example',
      'access-control-request-method': 'GET',
    },
  ),
  Scenario.one('cors other origin', _get, '/nodes/ok', headers: {'origin': 'https://other.example'}),
  Scenario.one('compression gzip', _get, '/formats/compressed', headers: {'accept-encoding': 'gzip'}),
  // The conventions.
  const Scenario('idempotency replay', [
    ScenarioStep(
      _post,
      '/conventions/orders',
      headers: {..._json, ..._user, 'idempotency-key': 'scenario-key-replay'},
      body: '{"title":"tea"}',
    ),
    ScenarioStep(
      _post,
      '/conventions/orders',
      headers: {..._json, ..._user, 'idempotency-key': 'scenario-key-replay'},
      body: '{"title":"tea"}',
    ),
  ]),
  const Scenario('idempotency key reused 422', [
    ScenarioStep(
      _post,
      '/conventions/orders',
      headers: {..._json, ..._user, 'idempotency-key': 'scenario-key-reused'},
      body: '{"title":"a"}',
    ),
    ScenarioStep(
      _post,
      '/conventions/orders',
      headers: {..._json, ..._user, 'idempotency-key': 'scenario-key-reused'},
      body: '{"title":"b"}',
    ),
  ]),
  Scenario.one('page first', _get, '/conventions/colours'),
  Scenario.one('page invalid cursor 422', _get, '/conventions/colours?cursor=abc'),
  // The work around a request.
  Scenario.one('stream ndjson', _get, '/pipeline/stream', headers: {'accept': 'application/x-ndjson'}),
  Scenario.one('stream csv', _get, '/pipeline/stream', headers: {'accept': 'text/csv'}),
  Scenario.one('stream server-sent events', _get, '/pipeline/stream', headers: {'accept': 'text/event-stream'}),
  const Scenario('outbox effect', [
    ScenarioStep(_post, '/pipeline/events', headers: _json, body: '{"title":"tea"}'),
    ScenarioStep(_get, '/pipeline/events', eventually: true),
  ]),
  const Scenario('job enqueued', [
    ScenarioStep(_post, '/pipeline/jobs', headers: _json, body: '{"title":"tea"}'),
    ScenarioStep(_get, '/pipeline/jobs', eventually: true),
  ]),
  Scenario.one(
    'upload ticket',
    _post,
    '/uploads',
    headers: {..._json, ..._user},
    body: '{"purpose":"note-image","contentType":"image/png","size":1024}',
  ),
];
