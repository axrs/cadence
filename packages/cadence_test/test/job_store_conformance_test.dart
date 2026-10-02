import 'package:cadence_test/cadence_test.dart';

void main() {
  runJobStoreConformance('FakeJobStore', () async => FakeJobStoreUnderTest());
}
