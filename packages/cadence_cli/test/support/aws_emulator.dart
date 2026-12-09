import 'package:cadence_aws/testing.dart';
import 'package:test/test.dart';

/// The variables of the AWS SDKs for the AWS Emulator of the tests.
///
/// [useEmulator] sets them before the first test of its group.
late Map<String, String> emulator;

/// The reason to skip a test with no emulator, or `null`.
final String? noEmulator = awsEmulatorSkip;

/// Gives the AWS Emulator to the tests of the group, and sets [emulator].
///
/// Call this function in each group that is skipped with [noEmulator]. Before the first test, it starts the shared
/// container of the emulator if no container runs. After the last test, it releases the container.
void useEmulator() {
  AwsEmulatorContainer? container;
  setUpAll(() async {
    final acquired = await AwsEmulatorContainer.acquire();
    container = acquired.valueOrNull;
    if (container == null) fail('The AWS Emulator is not available: ${acquired.issuesOrNull?.first.hint}');
    emulator = container!.environment;
  });
  tearDownAll(() async => container?.release());
}
