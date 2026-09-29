# cadence_auth

Authentication presets for cadence: JWT verification, OIDC, API keys and HTTP Basic.

Status: **pre-release**. This version verifies JWTs with a static
JWK set.

```dart
final verifier = JwtVerifier(const JwtRules(issuer: 'https://id.example', audience: 'shop-api'));
final keys = JwkSet.parse(jsonDecode(jwksBody));
final checked = keys.andThen((keys) => verifier.verify(token, keys));
```
