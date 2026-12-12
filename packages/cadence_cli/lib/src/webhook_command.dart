/// The command `cadence webhook send`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart' show StatusClass;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';

import 'exit_codes.dart';

/// The options of `cadence webhook send <provider> <type>`.
final class WebhookSendOptions {
  /// Makes the options.
  const WebhookSendOptions({required this.provider, required this.type, this.to, this.secret, this.id, this.data});

  /// The provider: `stripe` or `standard`.
  final String provider;

  /// The type of the event, for example `payment_intent.succeeded`.
  final String type;

  /// The path or the URL of the route, or `null` for `/webhooks/<provider>`.
  final String? to;

  /// The secret that signs the delivery, or `null` to read `CADENCE_WEBHOOK_SECRET`.
  final String? secret;

  /// The id of the event, or `null` for a new id.
  final String? id;

  /// The JSON text of the `data` of a `standard` event, or `null` for `{}`.
  final String? data;

  /// Reads the options from the [arguments] after `webhook`.
  ///
  /// The arguments are `send <provider> <type>`, then the options `--to <path or URL>`, `--secret <secret>`,
  /// `--id <event id>` and `--data <JSON>`. Each option can also have the form `--name=value`, and can occur one time only. If an
  /// argument is not correct, gives `null`.
  static WebhookSendOptions? tryParse(List<String> arguments) => switch (arguments) {
    ['send', final provider, final type, ...final rest] when !provider.startsWith('-') && !type.startsWith('-') =>
      switch (_valuesOf(rest)) {
        final values? => WebhookSendOptions(
          provider: provider,
          type: type,
          to: values['--to'],
          secret: values['--secret'],
          id: values['--id'],
          data: values['--data'],
        ),
        null => null,
      },
    _ => null,
  };

  /// The names of the options.
  static const _names = {'--to', '--secret', '--id', '--data'};

  /// Gives the value of each option of the [rest] of the arguments, by name.
  ///
  /// If an option is not known, has no value or an empty value, or occurs two times, gives `null`.
  static Map<String, String>? _valuesOf(List<String> rest) {
    final values = <String, String>{};
    for (var i = 0; i < rest.length; i++) {
      final argument = rest[i];
      final equals = argument.indexOf('=');
      final name = equals < 0 ? argument : argument.substring(0, equals);
      final value = equals >= 0 ? argument.substring(equals + 1) : rest.elementAtOrNull(++i);
      if (value == null || value.isEmpty || !_names.contains(name) || values.containsKey(name)) return null;
      values[name] = value;
    }
    return values;
  }
}

var _sends = 0;

/// Sends the [body] with the [headers] to [url] as a `POST`, and gives the status and the body of the response.
///
/// If the request does not complete, gives `Fail` with `Unavailable`. A function of this type does not throw.
typedef WebhookPost = Future<Checked<(int, String)>> Function(Uri url, Map<String, String> headers, List<int> body);

/// A [WebhookPost] with the `HttpClient` of `dart:io`.
///
/// If the request cannot reach the server, gives a `Fail`.
Future<Checked<(int, String)>> httpPost(Uri url, Map<String, String> headers, List<int> body) async {
  final client = HttpClient();
  try {
    final request = await client.postUrl(url);
    headers.forEach(request.headers.set);
    request.add(body);
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    return Pass((response.statusCode, text));
  } on Object catch (error) {
    return Fail(
      Issues.of(Issue(const Unavailable(), hint: Because('The request to the webhook route failed ($error).'))),
    );
  } finally {
    client.close(force: true);
  }
}

/// Runs `cadence webhook send` with the [options], and gives the exit code.
///
/// For `stripe`, the command takes the example event of the [WebhookSendOptions.type] from the samples. It gives
/// the event a new event id, and signs it as Stripe does. For `standard`, the event is the payload of
/// `OutgoingWebhooks`: `{"type", "timestamp", "data"}`, signed as Standard Webhooks with a secret `whsec_…`. Then
/// the command sends the event to the route. A path goes to `http://localhost:<port>`, where the port is the variable `PORT`, or 8080. The secret is the option `--secret`,
/// or the variable `CADENCE_WEBHOOK_SECRET`. Give the secret that the dev root gives to the authenticator.
///
/// The exit code is:
///
/// - [exitOk] if the route gives a `2xx`.
/// - [exitProblem] if the route gives another status, or the request does not complete.
/// - [exitUsage] if the provider, the type, the data or the secret is not correct.
///
/// This method does not throw.
Future<int> webhookSend(
  WebhookSendOptions options, {
  required StringSink out,
  required StringSink err,
  Map<String, String>? environment,
  WebhookPost post = httpPost,
  DateTime? now,
}) async {
  final variables = environment ?? Platform.environment;
  if (_targetOf(err, options, variables) case (final url, final secret)) {
    final signed = _signed(err, options, secret: secret, at: now ?? DateTime.now().toUtc());
    if (signed == null) return exitUsage;
    final (id, body, signature) = signed;
    final result = await post(url, {'content-type': 'application/json', ...signature}, body);
    return _sent(out, err, result, url: url, line: 'POST $url ${options.type} $id');
  }
  return exitUsage;
}

/// Gives the URL of the route and the secret of the [options], or `null` after a message to [err].
///
/// The [variables] give the secret if the options have none, and the port of a path.
(Uri, String)? _targetOf(StringSink err, WebhookSendOptions options, Map<String, String> variables) {
  if (!const {'stripe', 'standard'}.contains(options.provider)) {
    err.writeln(
      'cadence webhook send: the provider ${options.provider} has no samples. The providers are: stripe, standard.',
    );
    return null;
  }
  final secret = options.secret ?? variables['CADENCE_WEBHOOK_SECRET'];
  if (secret == null || secret.isEmpty) {
    err.writeln('cadence webhook send: give the secret with --secret, or set CADENCE_WEBHOOK_SECRET.');
    return null;
  }
  final to = options.to ?? '/webhooks/${options.provider}';
  final port = int.tryParse(variables['PORT'] ?? '') ?? 8080;
  final url = to.startsWith('/') ? Uri.parse('http://localhost:$port$to') : Uri.tryParse(to);
  if (url != null && url.hasScheme) return (url, secret);
  err.writeln('cadence webhook send: --to must be a path that starts with / or a URL, not $to.');
  return null;
}

/// Gives the id, the body and the headers of the signed event of the [options], or `null` after a message to [err].
(String, List<int>, Map<String, String>)? _signed(
  StringSink err,
  WebhookSendOptions options, {
  required String secret,
  required DateTime at,
}) {
  // The clock of some systems gives the same time two times. Thus the id also has a count.
  final count = '${DateTime.now().microsecondsSinceEpoch}_${++_sends}';
  return options.provider == 'stripe'
      ? _stripe(err, options, id: options.id ?? 'evt_cli_$count', secret: secret, at: at)
      : _standard(err, options, id: options.id ?? 'msg_cli_$count', secret: secret, at: at);
}

/// Writes the [result] of the `POST` to [url], and gives the exit code. The [line] names the request.
int _sent(StringSink out, StringSink err, Checked<(int, String)> result, {required Uri url, required String line}) {
  switch (result) {
    case Fail(:final issues):
      err.writeln('cadence webhook send: POST $url did not complete.');
      for (final issue in issues) {
        if (issue.hint case Because(:final reason)) err.writeln(reason);
      }
      return exitProblem;
    case Pass(value: (final status, final text)):
      out.writeln('$line: $status');
      if (text.isNotEmpty) out.writeln(text);
      return StatusClass.of(status) == .success ? exitOk : exitProblem;
  }
}

/// Gives the id, the body and the signature of a sample event of Stripe, or `null` after a message to [err].
(String, List<int>, Map<String, String>)? _stripe(
  StringSink err,
  WebhookSendOptions options, {
  required String id,
  required String secret,
  required DateTime at,
}) {
  final event = StripeSamples.of(options.type, id: id);
  if (event == null) {
    err.writeln(
      'cadence webhook send: stripe has no sample of ${options.type}. The types are: '
      '${StripeSamples.types.join(', ')}.',
    );
    return null;
  }
  final body = utf8.encode(jsonEncode(event));
  return (id, body, {'stripe-signature': StripeWebhookAuthenticator.signatureHeader(secret, at, body)});
}

/// Gives the id, the body and the headers of a Standard Webhooks event, or `null` after a message to [err].
(String, List<int>, Map<String, String>)? _standard(
  StringSink err,
  WebhookSendOptions options, {
  required String id,
  required String secret,
  required DateTime at,
}) {
  final StandardWebhookSigner signer;
  switch (StandardWebhookSigner.of([secret])) {
    case Fail():
      err.writeln('cadence webhook send: the secret of standard must be whsec_ and then base64.');
      return null;
    case Pass(:final value):
      signer = value;
  }
  final Object? data;
  try {
    data = jsonDecode(options.data ?? '{}');
  } on FormatException {
    err.writeln('cadence webhook send: --data must be JSON, not ${options.data ?? '{}'}.');
    return null;
  }
  final body = utf8.encode(jsonEncode({'type': options.type, 'timestamp': at.toIso8601String(), 'data': data}));
  return (id, body, signer.headers(id: id, at: at, body: body));
}
