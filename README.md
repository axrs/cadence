# cadence

A Dart HTTP service framework whose handlers run unchanged on a local server (shelf), on AWS Lambda and on dart_frog.

Status: **pre-release**.

## Working in this repository

This is a [pub workspace](https://dart.dev/tools/pub/workspaces): every package resolves its dependencies from the root.

```sh
dart pub get        # once, at the root
dart analyze
dart format --output=none --set-exit-if-changed .
```

Commit messages use only `feature`, `fix`, `chore`, `doc` and `test`.
