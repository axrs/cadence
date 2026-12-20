# cadence_treble_test

Test tools for [`cadence_treble`](../cadence_treble/README.md), the bridge between cadence and the
[treble](https://pub.dev/packages/treble) HTTP client. A test runs a treble client against the real handlers of an
app, with no HTTP, or plays the server with answers that a cadence server can give.

## What it does

- **`mkApp.wire`.** A treble `Wire` that sends each request to an `MkApp`. The `MkApp` does the after-response work
  and the checks of strict mode, as for `MkApp.send`. A failure of the `MkApp` fails the test.
- **`CadenceAnswer`.** Answers for treble's `MkWire`: `CadenceAnswer.of` encodes a body with the real contract, and
  `CadenceAnswer.problem` makes the problem body of the server from issue kinds.

## Install

Add the package to the `dev_dependencies` of the service:

```yaml
dev_dependencies:
  cadence_treble_test: ^1.0.0
```

The package is not on pub.dev yet. Until then, `pubspec_overrides.yaml` gives the path of a checkout: see
[Add a package of cadence](../../documentation/getting-started/installation.md#add-a-package-of-cadence). After that,
`dart pub add dev:cadence_treble_test` adds it.

## Example

<!-- sample: ../../documentation/samples/test/packages/cadence_treble_test.dart#testing -->
```dart
final client = CadenceClient(
  api: treble.Api(base: Uri.parse('https://notes.test'), wire: mkApp.wire),
);
wire.next(CadenceAnswer.problem(409, [Issue(const TextTaken('Buy milk'), at: IssuePath.body / 'text')]));
```

See [The Dart client](../../documentation/clients/dart-client.md) for the client tests in full.

## Its place in the packages

- It depends on `cadence`, `cadence_contract`, `cadence_test`, `cadence_treble`, `matcher`, `test_api` and `treble`.
- It is a separate package so that `cadence_treble`, a package for a client, does not depend on `cadence_test` at
  runtime.
