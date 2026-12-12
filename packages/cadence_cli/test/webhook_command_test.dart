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

/// Verifies a delivery to [url] with the Standard Webhooks authenticator and the [secret].
Future<AuthOutcome> _verifyStandard(Uri url, Map<String, String> headers, List<int> body, String secret) =>
    StandardWebhookAuthenticator<List<String>>(
      provider: 'standard',
      secrets: (s) => s,
      clock: _Fixed(now),
    ).authenticate(
      RawRequest(
        method: HttpMethod.post,
        uri: url,
        headers: Headers.of(headers),
        body: RequestBody.bytes(body),
        meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
      ),
      [secret],
    );

/// Verifies the [request] with the Stripe authenticator, and adds the outcome to [outcomes]. Then answers 202 if it passes or 401 if not.
Future<void> _answerStripe(HttpRequest request, List<AuthOutcome> outcomes) async {
  final body = (await request.toList()).expand((chunk) => chunk).toList();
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
}

void main() {
  late StringBuffer out;
  late StringBuffer err;

  setUp(() {
    out = StringBuffer();
    err = StringBuffer();
  });

  Future<int> send(List<String> arguments, FakePost post, {Map<String, String> environment = const {}}) => webhookSend(
    WebhookSendOptions.tryParse(arguments)!,
    out: out,
    err: err,
    environment: environment,
    post: post.call,
    now: now,
  );

  test('parse reads send, the provider, the type and the options', () {
    final options = WebhookSendOptions.tryParse(const [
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
  });

  for (final wrong in [
    ['send', 'stripe'],
    ['get', 'stripe', 'x'],
    ['send', 'stripe', 'x', '--to'],
    ['send', 'stripe', 'x', '--to', 'a', '--to', 'b'],
    ['send', 'stripe', 'x', '--json', 'a'],
    ['send', '--to', 'x'],
  ]) {
    test('parse refuses $wrong', () {
      expect(WebhookSendOptions.tryParse(wrong), isNull);
    });
  }

  group('a send of the Stripe sample with the secret of the environment', () {
    late FakePost post;
    late int code;
    setUp(() async {
      post = FakePost();
      code = await send(
        const ['send', 'stripe', 'payment_intent.succeeded', '--id', 'evt_9'],
        post,
        environment: {'CADENCE_WEBHOOK_SECRET': 'whsec_dev_signing_key', 'PORT': '9090'},
      );
    });

    test('sends the sample to /webhooks/<provider> on localhost:PORT', () {
      expect(code, exitOk);
      final (url, headers, body) = post.sent.single;
      expect((url, headers['content-type']), (Uri.parse('http://localhost:9090/webhooks/stripe'), 'application/json'));
      final event = jsonDecode(utf8.decode(body)) as Map<String, Object?>;
      expect((event['id'], event['type']), ('evt_9', 'payment_intent.succeeded'));
    });

    test('signs the sample with the secret', () async {
      final (_, headers, body) = post.sent.single;
      expect(await verify(headers, body, 'whsec_dev_signing_key'), isA<Authenticated>());
    });

    test('writes the delivery and its status', () {
      expect(out.toString(), 'POST http://localhost:9090/webhooks/stripe payment_intent.succeeded evt_9: 202\n');
    });
  });

  group('two sends with --secret and --to', () {
    late FakePost post;
    setUp(() async {
      post = FakePost();
      Future<int> sendOne() => send(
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
      await sendOne();
      await sendOne();
    });

    test('--to can be a URL', () {
      expect(post.sent.first.$1, Uri.parse('https://shop.test/hooks'));
    });

    test('--secret wins over the variable', () async {
      final (_, headers, body) = post.sent.first;
      expect(await verify(headers, body, 'whsec_flag_signing_key'), isA<Authenticated>());
    });

    test('each send has a new id', () {
      Object? idOf(List<int> bytes) => (jsonDecode(utf8.decode(bytes)) as Map<String, Object?>)['id'];
      expect(idOf(post.sent.first.$3), isNot(idOf(post.sent.last.$3)));
    });
  });

  for (final (name, arguments, environment, message) in [
    ('a provider that is not known', ['send', 'github', 'push'], {'CADENCE_WEBHOOK_SECRET': 's'}, ''),
    (
      'a type that is not known',
      ['send', 'stripe', 'customer.created'],
      {'CADENCE_WEBHOOK_SECRET': 's'},
      'The types are: payment_intent.succeeded, charge.refunded.',
    ),
    (
      'no secret',
      ['send', 'stripe', 'charge.refunded'],
      <String, String>{},
      'give the secret with --secret, or set CADENCE_WEBHOOK_SECRET',
    ),
    (
      'a --to that is not a path or a URL',
      ['send', 'stripe', 'charge.refunded', '--to', 'hooks'],
      {'CADENCE_WEBHOOK_SECRET': 's'},
      '',
    ),
  ]) {
    test('$name gives 64, and sends nothing', () async {
      final post = FakePost();
      expect(await send(arguments, post, environment: environment), exitUsage);
      expect(post.sent, isEmpty);
      expect(err.toString(), contains(message));
    });
  }

  group('standard', () {
    const secret = 'whsec_c3RhbmRhcmQgc2lnbmluZyBrZXkgb2YgdGhlIGNsaQ==';
    late FakePost post;
    late int code;
    setUp(() async {
      post = FakePost(204);
      code = await send(
        const ['send', 'standard', 'product.changed', '--id', 'msg_9', '--data', '{"id":"prd_1"}', '--secret', secret],
        post,
      );
    });

    test('sends the payload of OutgoingWebhooks with its id', () {
      expect(code, exitOk);
      final (url, headers, body) = post.sent.single;
      expect(url, Uri.parse('http://localhost:8080/webhooks/standard'));
      expect(jsonDecode(utf8.decode(body)), {
        'type': 'product.changed',
        'timestamp': '2026-12-08T12:00:00.000Z',
        'data': {'id': 'prd_1'},
      });
      expect(headers['webhook-id'], 'msg_9');
      expect(out.toString(), 'POST $url product.changed msg_9: 204\n');
    });

    test('signs the payload as Standard Webhooks', () async {
      final (url, headers, body) = post.sent.single;
      expect(await _verifyStandard(url, headers, body, secret), isA<Authenticated>());
    });
  });

  for (final (name, arguments, message) in [
    ('a secret that is not whsec_', ['send', 'standard', 'a.b', '--secret', 'plain'], 'must be whsec_'),
    (
      'data that is not JSON',
      ['send', 'standard', 'a.b', '--secret', 'whsec_c3RhbmRhcmQgc2lnbmluZyBrZXkgb2YgdGhlIGNsaQ==', '--data', '{no'],
      '--data must be JSON',
    ),
  ]) {
    test('standard refuses $name', () async {
      final post = FakePost();
      expect(await send(arguments, post), exitUsage);
      expect(post.sent, isEmpty);
      expect(err.toString(), contains(message));
    });
  }

  test('a status that is not 2xx gives 1', () async {
    expect(
      await send(const ['send', 'stripe', 'charge.refunded', '--secret', 's'], FakePost(401)),
      exitProblem,
    );
  });

  group('runCli', () {
    late FakePost post;
    late Future<int> Function(List<String>) cli;
    setUp(() async {
      final dir = await Directory.systemTemp.createTemp('cadence_cli_');
      addTearDown(() => dir.delete(recursive: true));
      await File('${dir.path}/cadence.yaml').writeAsString(shop);
      post = FakePost();
      cli = (arguments) => runCli(
        arguments,
        directory: dir,
        out: out,
        err: err,
        runner: FakeAppRunner(const Pass({})),
        post: post.call,
      );
    });

    test('runs webhook send', () async {
      expect(await cli(const ['webhook', 'send', 'stripe', 'charge.refunded', '--secret', 's']), exitOk);
      expect(post.sent, hasLength(1));
    });

    test('a wrong use of webhook send gives 64', () async {
      expect(await cli(const ['webhook', 'send', 'stripe']), exitUsage);
    });
  });

  test('a real delivery to a local server passes the Stripe authenticator', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final outcomes = <AuthOutcome>[];
    // The test server answers each request on its own. The stream does not wait for the answer.
    // ignore: avoid-passing-async-when-sync-expected
    server.listen((request) => _answerStripe(request, outcomes));
    final code = await webhookSend(
      WebhookSendOptions.tryParse([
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
    expect((err.toString(), code), ('', exitOk));
    expect(outcomes.single, isA<Authenticated>());
    expect(out.toString(), contains(': 202'));
  });
}
