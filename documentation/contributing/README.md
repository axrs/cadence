# Contributing

How to write and check the documentation.

For: The authors of cadence. This section describes cadence 0.1, a pre-release. Back to the [documentation home](../README.md).

## Pages

There are no pages yet.

## Samples

Each Dart sample on a page comes from a file in [`documentation/samples`](../samples/), the package
`cadence_doc_samples`. The package is in the workspace, so `dart analyze` and `dart test` build and test each
sample. In the file, a region starts at `// #docregion <name>` and stops at `// #enddocregion <name>`. On the page,
the line `<!-- sample: <file>#<name> -->` comes before the code block. `dart run tool/check_docs.dart` fails if the
block is not equal to the region.

<!-- sample: lib/concepts/checked.dart#describe -->
```dart
/// Gives a text for the [result] of [parsePort].
String describe(Checked<int> result) => switch (result) {
  Pass(:final value) => 'port $value',
  Fail(:final issues) => 'issues: ${issues.map((issue) => issue.code).join(', ')}',
};
```

To change a sample, change the file, run its test, and copy the region to the page.
