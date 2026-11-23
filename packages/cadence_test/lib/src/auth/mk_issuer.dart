/// The issuer of tokens for tests.
library;

import 'package:cadence_auth/cadence_auth.dart';

/// A [LocalIssuer] for tests, with a fixed issuer name.
///
/// Give it to `Oidc.forTest`, and make tokens with [token]. Use `MkClock` as the [clock] to control the time.
final class MkIssuer extends LocalIssuer {
  /// Makes the issuer for the [audience].
  MkIssuer({
    required super.audience,
    super.issuer = 'https://issuer.mk.test',
    super.algorithm,
    super.seed,
    super.clock,
  });

  @override
  String toString() => 'MkIssuer($issuer)';
}
