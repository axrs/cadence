/// The test helpers of `cadence_auth`.
///
/// - [MkIssuer]: signs tokens for a test, with a fixed issuer name.
/// - [expectJwtHardening]: sends the classic attacks on JWT verification to an app.
///
/// Use this library only in tests.
library;

// The library imports itself, so that the references in the comment above can name the exported types.
import 'auth.dart';

export 'src/auth/expect_jwt_hardening.dart';
export 'src/auth/mk_issuer.dart';
