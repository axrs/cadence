# Reference

Tables that the code generates, the CLI, `cadence.yaml` and the glossary.

For: Everyone, to look a fact up. This section describes cadence 0.1, a pre-release. Back to the [documentation home](../README.md).

## Pages

| Page | What it covers |
|---|---|
| [Issue kinds](issues.md) | Each issue kind: its code, its status, its params, its default source and whether a client can see it |
| [Decision nodes](nodes.md) | Each node of the decision diagram: its wire name, its phase, its status and the declaration that controls it |
| [The `cadence` command](cli.md) | Each command of the command line and its options |
| [`cadence.yaml`](cadence-yaml.md) | The keys of the configuration of a service for the command line |
| [Policies, headers and metrics](policies-headers-metrics.md) | The defaults of each policy, each header that cadence reads or writes, and each standard metric with its dimensions |
| [Lint rules](lints.md) | Each rule of `cadence_lints`: its severity, its message, its fix and what it examines |
| [The packages](packages.md) | Each package, the cadence packages that it depends on, and the imports that it must not use |
| [Glossary](glossary.md) | The words of the documentation, each with a link to the page that explains it |

`tool/gen_reference.dart` writes the pages that the code makes, and `tool/check_docs.dart` fails when one of them
is not equal to the code.
