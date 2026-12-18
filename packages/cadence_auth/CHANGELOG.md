# Changelog

## 1.0.0

- fix: check the session cookie before the store changes
- fix: note the last use of an API key only after its write; ApiKeyTouch gives Checked<void>
- fix: keep the session when its touch fails
- feature: let Sessions and SessionAuthenticator take their store from the deps, with withStore and storeOf
- feature: rename each public parse that gives null to tryParse

## 0.5.0

- feature: move the key of LocalIssuer to LocalIssuerKey
- feature: split the large files of webhooks, auth, uploads, aws and lambda
- feature: name the magic numbers of the other packages
- feature: wrap the hash of a session in a value type
- feature: wrap the id of a request in a value type

## 0.4.0

- feature: put the data last in the arguments of sql, sqlite, auth, webhooks, uploads and treble
- feature: name the optional arguments of the public functions of the core
- feature: name the optional arguments of the issue kinds
- feature: name the dependencies of the app deps in the test kit and the extensions
- feature: share the comparison in constant time and the upload id
- feature: move the test helpers out of the runtime of the extensions

## 0.3.0

- fix: give each reason one form, and follow the STE check
- feature: refuse a cross-site write
- feature: keep sessions in Postgres, SQLite and DynamoDB
- feature: authenticate with a session cookie
- feature: put the dependencies last in each public API

## 0.2.1

- fix: do not follow a redirect in the JWKS fetch
- fix: need Dart 3.11 in each package and starter
- fix: refuse base64 with bits after the end, and a time out of range, in the authenticators
- fix: read the scheme of a credential in linear time

## 0.2.0

- fix: clear the small DCM rules
- feature: make issues from a list that can be empty
- fix: show no null in the texts of the other packages

## 0.1.0

- feature: add Firebase and Entra ID presets
- feature: add Cognito and Auth0 presets
- feature: add BasicAuthenticator
- feature: add LocalIssuer, MkIssuer and expectJwtHardening
- feature: add AnyOf and freshAuth step-up
- feature: add hashed API keys and ApiKeyIssuer
- feature: add Oidc and BearerJwtAuthenticator
- feature: add cached JWKS fetching
- feature: add JWT verification
