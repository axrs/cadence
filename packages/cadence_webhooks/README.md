# cadence_webhooks

Incoming webhooks for cadence: signed requests from another company's server.

Status: **pre-release**.

```dart
final github = WebhookAuthenticator<ShopDeps>.hmac(
  provider: 'github',
  scheme: 'x-hub-signature-256',
  secrets: (deps) => deps.secrets.githubWebhook,
  signature: (request, body) => switch (request.header('x-hub-signature-256')) {
    final String value when value.startsWith('sha256=') =>
      WebhookSignature(payload: body, signatures: [hexBytes(value.substring(7))]),
    _ => null,
  },
);

Route.of(githubWebhook, (_) => const GitHubWebhookHandler(), authenticator: github);
```

| Request | Outcome |
|---|---|
| No signature header | `Refused(AuthenticationRequired(scheme: ...))`, 401 |
| A body larger than `maxBodyBytes` | `Refused(PayloadTooLarge)`, 413 |
| A signed time out of the tolerance | `Refused(AuthenticationInvalid('timestamp'))`, 401 |
| No secret gives the signature | `Refused(AuthenticationInvalid('signature'))`, 401 |
| A correct signature | `Authenticated(Identity(subject: 'webhook:<provider>', kind: CredentialKind.webhook))` |
