# Reference

Tables that the code generates, the CLI, `cadence.yaml` and the glossary.

For: Everyone, to look a fact up. This section describes cadence 0.1, a pre-release. Back to the [documentation home](../README.md).

## Pages

| Page | What it covers |
|---|---|
| [Issue kinds](issues.md) | Each issue kind: its code, its status, its params, its default source and whether a client can see it |

`tool/gen_reference.dart` writes the pages that the code makes, and `tool/check_docs.dart` fails when one of them
is not equal to the code.
