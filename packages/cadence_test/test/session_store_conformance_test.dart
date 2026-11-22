import 'package:cadence_test/cadence_test.dart';

void main() {
  runSessionStoreConformance('InMemorySessionStore', () async => InMemorySessionStoreUnderTest());
}
