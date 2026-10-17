import 'package:cadence_test/cadence_test.dart';

void main() {
  runRateLimitStoreConformance('InMemoryRateLimitStore', () async => InMemoryRateLimitStoreUnderTest());
}
