# cadence_contract

The shared part of cadence: data, schemas, issues, contracts and endpoints. A server and its clients use the same
contracts, so a request that the client makes is a request that the server reads. This package is part of cadence
0.1, a pre-release.

## What it does

- **Checked results.** Each operation that can fail gives a `Checked<T>`: a `Pass` with the value, or a `Fail`
  with every issue. A public API does not throw.
- **Schemas.** `const` rules read the data of a client and give each issue, with its code and its pointer.
- **Contracts.** A `Contract` reads and writes a value. A `RequestContract` reads the parts of a request, and a
  client can make the request from the same contract.
- **Endpoints.** An `Endpoint` declares the method, the path, the contracts, the responses and the conventions:
  authentication, idempotency, rate limits, caching, paging and versions.
- **Issues.** Each kind of issue has a code and a status, and gives the problem JSON of RFC 9457.

## Install

The package is not on pub.dev yet. Until it is, use a path dependency to a checkout of the cadence repository
(see [Installation](../../documentation/getting-started/installation.md)):

```yaml
dependencies:
  cadence_contract:
    path: ../cadence/packages/cadence_contract
```

When the package is on pub.dev, use `dart pub add cadence_contract`.

## Example

A rule of a body. Each field gives its own issues, so a client gets all of them in one response:

<!-- sample: ../../documentation/samples/lib/concepts/contracts.dart#incoming -->
```dart
/// The color of a note.
enum NoteColor {
  /// The default color.
  plain,

  /// A yellow note.
  yellow,

  /// A red note, for something urgent.
  red,
}

/// A new note, as a client sends it in the body of `POST /notes`.
final class IncomingNoteBody {
  /// Makes the body.
  const IncomingNoteBody({required this.text, required this.tags, required this.color, this.remindAt});

  /// The text, with no spaces at the start and the end.
  final String text;

  /// The tags, each one time.
  final List<String> tags;

  /// The color. If the client does not send it, the color is `plain`.
  final NoteColor color;

  /// When to remind the user, or `null` for no reminder.
  final DateTime? remindAt;

  /// The rule of the body. It is `const`, so the app reads it with no work at the start.
  static const schema = ObjectRule<IncomingNoteBody>(_read);

  static Checked<IncomingNoteBody> _read(ObjectReader f) {
    final text = f.required('text', const TextRule(trim: true, minLength: 1, maxLength: 280));
    final tags = f.withDefault('tags', const Many(TextRule(maxLength: 20), maxItems: 5, unique: true), <String>[]);
    final color = f.withDefault('color', const Choice(NoteColor.values), NoteColor.plain);
    final remindAt = f.optional('remindAt', const Timestamp());
    return f.build(
      () => IncomingNoteBody(text: text.value, tags: tags.value, color: color.value, remindAt: remindAt.value),
    );
  }
}
```

[example/example.dart](example/example.dart) reads good and bad data with a rule like this, and runs with
`dart run example/example.dart`.

## Its place in the packages

- It depends on no other package.
- It does not import `dart:io`, `dart:html`, `shelf`, `dart_frog`, Flutter, or another cadence package. Thus a
  Flutter app, a web app and a server can use it.
- `cadence`, the code generator `cadence_contract_gen` and each client of an app use it. An app keeps its contracts
  in a `<app>_contracts` package, which does not import the service.

`dart run tool/check_imports.dart` checks these rules. See [Packages](../../documentation/reference/packages.md).

## Documentation

- [Contracts](../../documentation/concepts/contracts.md) and [Checked and issues](../../documentation/concepts/checked-and-issues.md)
- [Generated contracts](../../documentation/guides/generated-contracts.md)
- [Clients](../../documentation/clients/README.md)
- [The issue kinds](../../documentation/reference/issues.md)
- [The problem format](../../documentation/guides/problem-details.md): the error responses, for the clients of an API
