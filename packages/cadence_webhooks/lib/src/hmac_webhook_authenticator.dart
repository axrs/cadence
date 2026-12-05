part of 'webhook_authenticator.dart';

final class _HmacWebhookAuthenticator<D> extends WebhookAuthenticator<D> {
  _HmacWebhookAuthenticator({
    required super.provider,
    required super.scheme,
    required super.secrets,
    required ReadSignature signature,
    List<int> Function(String secret)? key,
    super.tolerance,
    super.replay,
    super.clock,
    super.maxBodyBytes,
  }) : _signature = signature,
       _key = key;

  final ReadSignature _signature;
  final List<int> Function(String secret)? _key;

  @override
  WebhookSignature? signatureOf(RawRequest request, Uint8List body) => _signature(request, body);

  @override
  List<int> keyOf(String secret) => _key?.call(secret) ?? super.keyOf(secret);
}
