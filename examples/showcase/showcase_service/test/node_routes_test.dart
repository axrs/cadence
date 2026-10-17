import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:showcase_service/showcase_service.dart';
import 'package:test/test.dart';

final app = buildShowcaseApp(
  const ShowcaseRoot(),
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
).valueOrNull!;

/// Sends the request to the app, with no server.
Future<RawResponse> send(HttpMethod method, String path, {Map<String, String> headers = const {}, String? body}) =>
    app.call(
      RawRequest(
        method: method,
        uri: Uri.parse(path),
        headers: Headers.of({'accept': 'application/json', ...headers}),
        body: body == null ? RequestBody.empty() : RequestBody.bytes(utf8.encode(body)),
        meta: const RequestMeta(requestId: 'req_1', source: 'test'),
      ),
    );

const json = {'content-type': 'application/json'};

void main() {
  test('the app builds with no warning', () {
    expect(app.warnings, isEmpty);
  });

  for (final (name, method, path, headers, body, status) in [
    ('to_content gives 200', HttpMethod.get, '/nodes/ok', <String, String>{}, null, 200),
    ('create gives 201', HttpMethod.post, '/nodes/created', <String, String>{}, null, 201),
    ('a reply with no body gives 204', HttpMethod.delete, '/nodes/no-content', <String, String>{}, null, 204),
    ('is_done gives 202', HttpMethod.post, '/nodes/accepted', <String, String>{}, null, 202),
    ('see_other gives 303', HttpMethod.post, '/nodes/see-other', <String, String>{}, null, 303),
    ('has_multiple_choices gives 300', HttpMethod.get, '/nodes/multiple-choices', <String, String>{}, null, 300),
    ('a found resource gives 200', HttpMethod.get, '/nodes/resources/here', <String, String>{}, null, 200),
    ('missing gives 404', HttpMethod.get, '/nodes/resources/nothing', <String, String>{}, null, 404),
    ('gone_permanently gives 410', HttpMethod.get, '/nodes/resources/gone', <String, String>{}, null, 410),
    ('moved_permanently gives 301', HttpMethod.get, '/nodes/resources/moved', <String, String>{}, null, 301),
    ('moved_temporarily gives 307', HttpMethod.get, '/nodes/resources/away', <String, String>{}, null, 307),
    ('if_none_match gives 304', HttpMethod.get, '/nodes/resources/here', {'if-none-match': '"here.1"'}, null, 304),
    ('if_match gives 412', HttpMethod.put, '/nodes/resources/here', {'if-match': '"here.0"'}, null, 412),
    ('a missing If-Match gives 428', HttpMethod.put, '/nodes/resources/here', <String, String>{}, null, 428),
    ('a matched If-Match gives 204', HttpMethod.put, '/nodes/resources/here', {'if-match': '"here.1"'}, null, 204),
    ('is_authorized gives 401 with no token', HttpMethod.get, '/nodes/signed-in', <String, String>{}, null, 401),
    (
      'is_authorized gives 401 for a wrong token',
      HttpMethod.get,
      '/nodes/signed-in',
      {'authorization': 'Bearer x'},
      null,
      401,
    ),
    ('a signed in caller gets 200', HttpMethod.get, '/nodes/signed-in', {'authorization': 'Bearer usr_1'}, null, 200),
    ('a correct body gives 200', HttpMethod.post, '/nodes/body', json, '{"title":"a note"}', 200),
    ('is_content_too_large gives 413', HttpMethod.post, '/nodes/body', json, '{"title":"${'x' * 80}"}', 413),
    ('is_content_type_accepted gives 415', HttpMethod.post, '/nodes/body', {'content-type': 'text/plain'}, 'a', 415),
    ('from_content gives 400 for a body that is not JSON', HttpMethod.post, '/nodes/body', json, '{', 400),
    (
      'from_content gives 422 for a title that is too long',
      HttpMethod.post,
      '/nodes/body',
      json,
      '{"title":"${'x' * 41}"}',
      422,
    ),
    ('is_forbidden gives 403', HttpMethod.get, '/nodes/forbidden', <String, String>{}, null, 403),
    ('is_paid gives 402', HttpMethod.get, '/nodes/payment-required', <String, String>{}, null, 402),
    ('process_has_conflict gives 409', HttpMethod.post, '/nodes/conflict', <String, String>{}, null, 409),
    ('the safety net gives 500', HttpMethod.get, '/nodes/failure', <String, String>{}, null, 500),
    ('the deadline gives 504', HttpMethod.get, '/nodes/timeout', <String, String>{}, null, 504),
    ('is_method_implemented gives 501', const HttpMethod('PROPFIND'), '/nodes/ok', <String, String>{}, null, 501),
    ('route_matched gives 404', HttpMethod.get, '/nothing', <String, String>{}, null, 404),
    ('is_method_allowed gives 405', HttpMethod.patch, '/nodes/ok', <String, String>{}, null, 405),
    ('is_method_options gives 204', HttpMethod.options, '/nodes/ok', <String, String>{}, null, 204),
    ('is_method_trace gives 405', HttpMethod.trace, '/nodes/ok', <String, String>{}, null, 405),
    ('accept_matches gives 406', HttpMethod.get, '/nodes/ok', {'accept': 'text/csv'}, null, 406),
    ('is_uri_too_long gives 414', HttpMethod.get, '/nodes/ok?q=${'x' * 9000}', <String, String>{}, null, 414),
    ('are_headers_too_large gives 431', HttpMethod.get, '/nodes/ok', {'x-big': 'x' * 17000}, null, 431),
  ]) {
    test(name, () async {
      final response = await send(method, path, headers: headers, body: body);
      expect(response.status, status, reason: utf8.decode(response.body.bytes ?? const []));
    });
  }

  test('a 200 has the message, and a problem has its issues', () async {
    final ok = await send(HttpMethod.get, '/nodes/ok');
    expect(jsonDecode(utf8.decode(ok.body.bytes!)), {'message': 'ok'});
    final paid = await send(HttpMethod.get, '/nodes/payment-required');
    expect(paid.body.contentType, startsWith('application/problem+json'));
    expect(jsonDecode(utf8.decode(paid.body.bytes!)), containsPair('status', 402));
  });
}
