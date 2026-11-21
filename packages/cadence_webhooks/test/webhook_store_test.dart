import 'package:cadence_webhooks/testing.dart';

void main() {
  runWebhookStoreConformance('InMemoryWebhookStore', () async => InMemoryWebhookStoreUnderTest());
}
