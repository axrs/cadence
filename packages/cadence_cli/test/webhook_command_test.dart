import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_cli/src/webhook_command.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';
import 'package:test/test.dart';

import 'support/fake_app_runner.dart';

final now = DateTime.utc(2026, 12, 8, 12);

/// Keeps each request, and gives the [status].
final class FakePost {
  FakePost([this.status = 202]);
  final int status;
  final sent = <(Uri, Map<String, String>, List<int>)>[];

  Future<Checked<(int, String)>> call(Uri url, Map<String, String> headers, List<int> body) async {
    sent.add((url, headers, body));
    return Pass((status, ''));
  }
}

/// Verifies a delivery with the Stripe preset, as the app does.
Future<AuthOutcome> verify(Map<String, String> headers, List<int> body, String secret) =>
    StripeWebhookAuthenticator<String>(secrets: (_) => [secret], clock: _Fixed(now)).authenticate(
      RawRequest(
        method: HttpMethod.post,
        uri: Uri.parse('/webhooks/stripe'),
        headers: Headers.of(headers),
        body: RequestBody.bytes(body),
        meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
      ),
      'deps',
    );

final class _Fixed implements Clock {
  const _Fixed(this.time);
  final DateTime time;
  @override
  DateTime now() => time;
}

void main() {
  late StringBuffer out;
  late StringBuffer err;

  setUp(() {
    out = StringBuffer();
    err = StringBuffer();
  });

  Future<int> send(List<String> arguments, FakePost post, {Map<String, String> environment = const {}}) => webhookSend(
    WebhookSendOptions.parse(arguments)!,
    out: out,
    err: err,
    environment: environment,
    post: post.call,
    now: now,
  );

  test('parse reads send, the provider, the type and the options', () {
    final options = WebhookSendOptions.parse(const [
      'send',
      'stripe',
      'charge.refunded',
      '--to=/hooks',
      '--secret',
      's',
      '--id',
      'evt_9',
    ])!;
    expect(
      (options.provider, options.type, options.to, options.secret, options.id),
      (
        'stripe',
        'charge.refunded',
        '/hooks',
        's',
        'evt_9',
      ),
    );
    for (final wrong in [
      ['send', 'stripe'],
      ['get', 'stripe', 'x'],
      ['send', 'stripe', 'x', '--to'],
      ['send', 'stripe', 'x', '--to', 'a', '--to', 'b'],
      ['send', 'stripe', 'x', '--json', 'a'],
      ['send', '--to', 'x'],
    ]) {
      expect(WebhookSendOptions.parse(wrong), isNull, reason: '$wrong');
    }
  });

  test('sends the sample, signed with the secret, to /webhooks/<provider> on localhost:PORT', () async {
    final post = FakePost();
    final code = await send(
      const ['send', 'stripe', 'payment_intent.succeeded', '--id', 'evt_9'],
      post,
      environment: {'CADENCE_WEBHOOK_SECRET': 'whsec_dev_signing_key', 'PORT': '9090'},
    );
    expect(code, exitOk);
    final (url, headers, body) = post.sent.single;
    expect(url, Uri.parse('http://localhost:9090/webhooks/stripe'));
    expect(headers['content-type'], 'application/json');
    final event = jsonDecode(utf8.decode(body)) as Map<String, Object?>;
    expect((event['id'], event['type']), ('evt_9', 'payment_intent.succeeded'));
    expect(await verify(headers, body, 'whsec_dev_signing_key'), isA<Authenticated>());
    expect(out.toString(), 'POST http://localhost:9090/webhooks/stripe payment_intent.succeeded evt_9: 202\n');
  });

  test('--secret wins over the variable, --to can be a URL, and each send has a new id', () async {
    final post = FakePost();
    for (var i = 0; i < 2; i++) {
      await send(
        const [
          'send',
          'stripe',
          'charge.refunded',
          '--secret',
          'whsec_flag_signing_key',
          '--to',
          'https://shop.test/hooks',
        ],
        post,
        environment: {'CADENCE_WEBHOOK_SECRET': 'whsec_env_signing_key'},
      );
    }
    final [(url, headers, body), (_, _, second)] = post.sent;
    expect(url, Uri.parse('https://shop.test/hooks'));
    expect(await verify(headers, body, 'whsec_flag_signing_key'), isA<Authenticated>());
    Object? idOf(List<int> bytes) => (jsonDecode(utf8.decode(bytes)) as Map<String, Object?>)['id'];
    expect(idOf(body), isNot(idOf(second)));
  });

  test('a provider, a type or a secret that is not known gives 64, and sends nothing', () async {
    final post = FakePost();
    const secret = {'CADENCE_WEBHOOK_SECRET': 's'};
    expect(await send(const ['send', 'github', 'push'], post, environment: secret), exitUsage);
    expect(await send(const ['send', 'stripe', 'customer.created'], post, environment: secret), exitUsage);
    expect(await send(const ['send', 'stripe', 'charge.refunded'], post), exitUsage);
    expect(
      await send(const ['send', 'stripe', 'charge.refunded', '--to', 'hooks'], post, environment: secret),
      exitUsage,
    );
    expect(post.sent, isEmpty);
    expect(err.toString(), contains('The types are: payment_intent.succeeded, charge.refunded.'));
    expect(err.toString(), contains('give the secret with --secret, or set CADENCE_WEBHOOK_SECRET'));
  });

  test('standard sends the payload of OutgoingWebhooks, signed as Standard Webhooks', () async {
    const secret = 'whsec_c3RhbmRhcmQgc2lnbmluZyBrZXkgb2YgdGhlIGNsaQ==';
    final post = FakePost(204);
    final code = await send(
      const ['send', 'standard', 'product.changed', '--id', 'msg_9', '--data', '{"id":"prd_1"}', '--secret', secret],
      post,
    );
    expect(code, exitOk);
    final (url, headers, body) = post.sent.single;
    expect(url, Uri.parse('http://localhost:8080/webhooks/standard'));
    expect(jsonDecode(utf8.decode(body)), {
      'type': 'product.changed',
      'timestamp': '2026-12-08T12:00:00.000Z',
      'data': {'id': 'prd_1'},
    });
    expect(headers['webhook-id'], 'msg_9');
    final receiver = StandardWebhookAuthenticator<List<String>>(
      provider: 'standard',
      secrets: (s) => s,
      clock: _Fixed(now),
    );
    final outcome = await receiver.authenticate(
      RawRequest(
        method: HttpMethod.post,
        uri: url,
        headers: Headers.of(headers),
        body: RequestBody.bytes(body),
        meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
      ),
      const [secret],
    );
    expect(outcome, isA<Authenticated>());
    expect(out.toString(), 'POST $url product.changed msg_9: 204\n');
  });

  test('standard refuses a secret that is not whsec_, and data that is not JSON', () async {
    final post = FakePost();
    expect(await send(const ['send', 'standard', 'a.b', '--secret', 'plain'], post), exitUsage);
    expect(
      await send(const [
        'send',
        'standard',
        'a.b',
        '--secret',
        'whsec_c3RhbmRhcmQgc2lnbmluZyBrZXkgb2YgdGhlIGNsaQ==',
        '--data',
        '{no',
      ], post),
      exitUsage,
    );
    expect(post.sent, isEmpty);
    expect(err.toString(), contains('must be whsec_'));
    expect(err.toString(), contains('--data must be JSON'));
  });

  test('a status that is not 2xx gives 1', () async {
    expect(
      await send(const ['send', 'stripe', 'charge.refunded', '--secret', 's'], FakePost(401)),
      exitProblem,
    );
  });

  test('runCli runs webhook send, and a wrong use gives 64', () async {
    final dir = await Directory.systemTemp.createTemp('cadence_cli_');
    addTearDown(() => dir.delete(recursive: true));
    await File('${dir.path}/cadence.yaml').writeAsString(shop);
    final post = FakePost();
    Future<int> cli(List<String> arguments) => runCli(
      arguments,
      directory: dir,
      out: out,
      err: err,
      runner: FakeAppRunner(const Pass({})),
      post: post.call,
    );
    expect(await cli(const ['webhook', 'send', 'stripe', 'charge.refunded', '--secret', 's']), exitOk);
    expect(post.sent, hasLength(1));
    expect(await cli(const ['webhook', 'send', 'stripe']), exitUsage);
  });

  test('a real delivery to a local server passes the Stripe authenticator', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final outcomes = <AuthOutcome>[];
    // The test server answers each request on its own. The stream does not wait for the answer.
    // ignore: avoid-passing-async-when-sync-expected
    server.listen((request) async {
      final body = [for (final chunk in await request.toList()) ...chunk];
      final headers = <String, String>{};
      request.headers.forEach((name, values) => headers[name] = values.join(', '));
      final outcome = await StripeWebhookAuthenticator<String>(secrets: (_) => ['whsec_dev_signing_key']).authenticate(
        RawRequest(
          method: HttpMethod.post,
          uri: request.uri,
          headers: Headers.of(headers),
          body: RequestBody.bytes(body),
          meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
        ),
        'deps',
      );
      outcomes.add(outcome);
      request.response.statusCode = outcome is Authenticated ? 202 : 401;
      await request.response.close();
    });
    final code = await webhookSend(
      WebhookSendOptions.parse([
        'send',
        'stripe',
        'payment_intent.succeeded',
        '--to',
        'http://127.0.0.1:${server.port}/webhooks/stripe',
      ])!,
      out: out,
      err: err,
      environment: const {'CADENCE_WEBHOOK_SECRET': 'whsec_dev_signing_key'},
    );
    expect(err.toString(), isEmpty);
    expect(code, exitOk);
    expect(outcomes.single, isA<Authenticated>());
    expect(out.toString(), contains(': 202'));
  });
}
