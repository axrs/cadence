import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// A new password and its confirmation. Both fields are sensitive, and a `Refined` rule checks that they agree.
typedef _NewPassword = (String, String);

Checked<_NewPassword> _readPasswords(ObjectReader f) {
  final password = f.required('password', const SensitiveField(TextRule()));
  final confirm = f.required('confirm', const SensitiveField(TextRule()));
  f.optional('codes', const Many(SensitiveField(TextRule()), unique: true));
  return f.build(() => (password.value, confirm.value));
}

bool _same(_NewPassword passwords) => passwords.$1 == passwords.$2;

IssueKind _notSame(_NewPassword _) => const Malformed('passwords');

Checked<_NewPassword> _read(RequestReader r) {
  final body = r.body(const Refined(ObjectRule(_readPasswords), _same, _notSame));
  return r.build(() => body.value);
}

const _change = Endpoint<_NewPassword>(
  name: 'ChangePassword',
  method: HttpMethod.post,
  path: '/password',
  incoming: RequestContract<_NewPassword>(name: 'IncomingChangePassword', read: _read, body: .required),
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'a change of a password'),
  responses: {204: ResponseSpec.empty()},
);

final class _Change extends ActionHandler<_NewPassword> {
  const _Change();

  @override
  Future<Reply> handle(_NewPassword incoming, RequestContext ctx) async => const Reply.noContent();
}

/// Sends the [data] to the app, and gives the status, the body and the trace as texts.
Future<(int, String, String)> _send(Object? data) async {
  final app = MkApp<void>(routes: [Route<_NewPassword, void>.of(_change, (_) => const _Change())], deps: null);
  final raw = MkRequest.post(
    '/password',
    data: data,
  ).toRaw(codecs: app.app.codecs, versions: app.app.versions, requestId: 'req_1').valueOrNull!;
  final handled = await app.app.handle(raw);
  final body = utf8.decode(handled.response.body.bytes ?? const []);
  return (handled.response.status, body, '${handled.trace.toData(redaction: const Redaction.standard())}');
}

void main() {
  test('a Refined rule of two sensitive fields shows neither value in the problem or the trace', () async {
    final (status, body, trace) = await _send({'password': 'hunter2', 'confirm': 'hunter3'});
    expect(status, 400);
    expect(body, allOf(contains('cadence.malformed'), isNot(contains('hunter'))));
    expect(trace, isNot(contains('hunter')));
  });

  test('a duplicate in a unique list of sensitive items shows the value in neither place', () async {
    final (status, body, trace) = await _send({
      'password': 'p',
      'confirm': 'p',
      'codes': ['s3cret-code', 's3cret-code'],
    });
    expect(status, 422);
    expect(body, allOf(contains('cadence.duplicate_item'), isNot(contains('s3cret'))));
    expect(trace, isNot(contains('s3cret')));
  });
}
