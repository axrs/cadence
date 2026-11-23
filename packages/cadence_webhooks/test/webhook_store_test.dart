import 'package:cadence_test/webhooks.dart';

void main() {
  runWebhookStoreConformance('InMemoryWebhookStore', () async => InMemoryWebhookStoreUnderTest());
}
