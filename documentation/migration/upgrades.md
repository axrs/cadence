# Upgrades between versions

Move a service to a newer version of cadence: read the changelogs, run `cadence upgrade`, generate the contracts
again, and let the snapshots show each change that a client can see. This page describes cadence 0.1, a
pre-release.

## When to use it

Use this page each time that you change the versions of the cadence packages. The packages have their own
versions. For example, `cadence` and `cadence_shelf` do not have the same version number.

## The versions

The cadence packages follow [semver](https://semver.org), with the rules of a version before 1.0:

| Phase | A new feature | A fix | A change that is not compatible |
|---|---|---|---|
| 0.x, now | A patch version | A patch version | A patch version. The changelog tells it |
| 1.0 and later | A minor version | A patch version | A major version |

Thus, before 1.0, a patch version can change an API. Read the changelog of each package for each version between
your version and the new version. Each package has a `CHANGELOG.md`, with one line for each change that a user can
see.

## Steps

1. **Commit your work**, so that you can compare the files after the upgrade.
2. **Read the changelogs** of the packages that change.
3. **Run `cadence upgrade`** in the service. It does these steps:
   - It runs `dart pub upgrade` for each cadence package in the `pubspec.lock` of the service or of its workspace.
   - It writes each package that changed its version.
   - It runs the codemods whose version the upgrade goes past, on the code of the app and on `test` and `bin`.
   - It runs `cadence check`, and gives its exit code.
4. **Generate the contracts again:** `dart run build_runner build`. A new `cadence_contract_gen` can write
   different code.
5. **Run the tests:** `dart test`. The [contract snapshots](../testing/contracts.md) show each change that a client
   can see. A safe change writes the new file. A breaking change fails.
6. **Compare with the commit before the upgrade:** `cadence diff HEAD`. It compares the snapshot of each version
   with its file at the git reference, and gives `1` if a change is breaking.
7. **Review the changed files**, and commit them.

Use `cadence upgrade --offline` to resolve only from the packages on the computer.

## Codemods

A codemod is a change to the source code that an upgrade needs, for example for a renamed API. The list of codemods
of cadence 0.1 is empty: the first renamed API adds its codemod. This example shows the form of a codemod for a
rename:

<!-- sample: ../samples/test/migration_upgrade_test.dart#codemod -->
```dart
/// A codemod for a rename. The list `codemods` of cadence 0.1 is empty; this one is an example.
const renameReject = RenameIdentifier(
  name: 'rename_reject',
  package: 'cadence',
  version: '0.2.0',
  from: 'Reject',
  to: 'Refuse',
);
```

The codemod changes each full identifier, also in a comment or a string, and not a part of a longer name. Here is
the code before and after:

<!-- sample: ../samples/test/migration_upgrade_test.dart#before-after -->
```dart
  test('the codemod changes each full identifier, and not a longer name', () {
    const before = '''
Reply<OutgoingNote> missing() => Reject(Issues.of(const NotFound(resource: 'note')));
final rejected = RejectCount();
''';
    const after = '''
Reply<OutgoingNote> missing() => Refuse(Issues.of(const NotFound(resource: 'note')));
final rejected = RejectCount();
''';
    expect(renameReject.apply(before), after);
    expect(renameReject.apply(after), isNull);
  });
```

`cadence upgrade` runs a codemod only if the upgrade goes past its version:

<!-- sample: ../samples/test/migration_upgrade_test.dart#versions -->
```dart
test('an upgrade runs each codemod whose version it goes past', () {
  const all = [renameReject];
  expect(codemodsFor(all, {'cadence': '0.1.93'}, {'cadence': '0.2.0'}), [renameReject]);
  expect(codemodsFor(all, {'cadence': '0.1.93'}, {'cadence': '0.1.94'}), isEmpty);
  expect(codemodsFor(all, {'cadence': '0.2.0'}, {'cadence': '0.2.1'}), isEmpty);
});
```

## Changes to the contracts

A new version of cadence can change what the app tells a client, with no change to your code. For example,
`cadence` 0.1.93 documents the `304` of the route of the OpenAPI document. The snapshot test finds such a change:

| The snapshot test | What it means | Do |
|---|---|---|
| Passes with no new file | The upgrade changes nothing that a client sees | Nothing |
| Writes a new file | A safe change, for example a new description or a new response | Review the file, and commit it |
| Fails | A breaking change, for example a removed field | Read the changelog. If the version of the API is released, keep the old shape or add a version of the API |

The versions of your API are a different subject. [API versions](../concepts/versions.md) tells how to deprecate a
field or a version for your clients.

## Limits

- `cadence upgrade` does not change a version constraint in a `pubspec.yaml`. If the new version is outside the
  constraint, change the constraint first, then run the command.
- A codemod changes text. It does not know the types, so review each changed file.
- Before 1.0, a change to the API of cadence can come in any version. The changelog tells it.

