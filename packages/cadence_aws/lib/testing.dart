/// The test helpers of `cadence_aws`: the AWS Emulator in a container that the tests share.
///
/// Import this library only in tests and in local tools. It starts a container with `docker` or `podman`.
library;

export 'src/aws_emulator_container.dart';
