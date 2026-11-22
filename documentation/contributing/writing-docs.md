# Writing the documentation

How to write a page of the documentation, how to add a sample, and how a change to cadence keeps the pages
correct. This page describes cadence 0.1, a pre-release.

The documentation is Markdown in `documentation/`, read on the host of the repository. There is no generated site.
The documentation says how to use cadence. Each page stands on its own.

## The tree

Each section is a folder with a `README.md` index. The index lists each page of the folder, and the home page
[`documentation/README.md`](../README.md) lists each section. A page that no index links to fails the check.

| Folder | Kind of page | For |
|---|---|---|
| `getting-started/` | Installation, the first service, the project layout | A new user, in the first hour |
| `tutorial/` | One service built step by step | A new user, in the first day |
| `concepts/` | One idea for each page | A user who wants to understand |
| `guides/` | One feature for each page | A user with a task |
| `testing/` | The test kit, contract tests, conformance | A user who writes tests |
| `operations/` | Logs, metrics, health, traces, production | A user who runs a service |
| `runtimes/` | shelf, AWS Lambda, dart_frog, relic, `cadence_server` | A user who deploys |
| `clients/` | OpenAPI, the Dart client, shared contracts | The authors of clients |
| `reference/` | Generated tables, the CLI, `cadence.yaml`, the glossary | Everyone, to look a fact up |
| `cookbook/` | Complete, tested recipes | A user with a known problem |
| `migration/` | From shelf, from dart_frog, between versions | A user with an existing service |
| `contributing/` | The rules of the code and of the documentation | The authors of cadence |

## The style

Write in a plain style:

- Use plain, direct sentences. Say what the reader does and what happens.
- Use a table to compare options, statuses or settings.
- Give examples in Dart, from the samples package (see [Samples](#samples)).
- Link to other pages with relative links.
- Use the words of the API and of the glossary. Use one word for one thing.
- Write `Pass` and `Fail`, not "success" and "error". Write "issue" for one problem and "problem document" for the
  response body.
- Describe only what is built. Do not promise a feature.

ASD-STE100 is the rule for code comments only, so the comments in a sample are in STE and the prose is not.
`dart run tool/check_ste.dart` checks some of its rules in the comments: see [The STE check](#the-ste-check).

Each page starts with a title, one paragraph that says what the page is for, and the version of cadence that it
describes: "This page describes cadence 0.1, a pre-release."

## The kinds of page

Each kind of page has a template. Copy the headings, and remove a heading only if it has nothing to say.

### A concept

One idea for each page, in `concepts/`.

```markdown
# <The concept>

<One paragraph: what the idea is, and why a user cares.> This page describes cadence 0.1, a pre-release.

## The idea
<The terms, each defined one time. A sample.>

## How it fits
<What it works with. Links to the other concepts.>

## Where to use it
<Links to the guides that use it.>

```

### A guide

One feature for each page, in `guides/`, `testing/`, `operations/` or `clients/`.

```markdown
# <The feature>

<One paragraph: the task that the feature does.> This page describes cadence 0.1, a pre-release.

## When to use it
## Setup
## Options
<A table: option, type, default, what it does.>
## Issues and statuses
<A table: issue kind, status, when.>
## Tests
<A sample test with the Mk* and Fake* kit.>
## Limits
```

### A tutorial step

One step for each page, in `tutorial/`. The code of each step is a folder in `examples/tutorial`, and the page
takes its samples from it, with a sample mark such as
`<!-- sample: ../../examples/tutorial/step_02/lib/x.dart#name -->`.

After the line `<!-- files: step_NN -->`, a table gives each file that changed from the step before, with the
change `New`, `Changed` or `Removed`. The test `documentation/samples/test/tutorial_test.dart` compares the table
with the real difference between the folders. The name of the package of a step does not count as a change.

```markdown
# Step <n>: <what the step adds>

<What the reader has at the start, and what they have at the end.>

## <One heading for each change>
<The change, a sample, and the command to run.>

## Check it
<The command and its output.>

Next: [Step <n + 1>](<file>.md).
```

### A runtime

One runtime for each page, in `runtimes/`: the setup, the configuration, the deploy, the limits of the runtime, and
what differs from shelf.

### A recipe

One problem for each page, in `cookbook/`. A recipe is complete: the reader can copy it and run it. Its code is in
`examples/cookbook`, with a test.

```markdown
# <The problem, as the reader says it>

<One paragraph: the problem and the result.> This page describes cadence 0.1, a pre-release.

## The recipe
## How it works
## Variations
```

### A reference page

A page in `reference/` is a table to look a fact up. If the code can make the table, a tool makes the page, and
the check compares the page with the code. Do not change a generated page by hand.

### A migration guide

A page in `migration/` starts from the code that the reader has. It gives each change as a "before" sample and an
"after" sample, in the order that keeps the service running.

## Samples

Each Dart sample on a page comes from a file in [`documentation/samples`](../samples/), the package
`cadence_doc_samples`. The package is in the workspace, so `dart analyze` and `dart test` build and test each
sample. A page never holds Dart code that the checks do not build.

1. Put the code in a file under `documentation/samples/lib/<section>/`.
2. Mark the region: `// #docregion <name>` before it and `// #enddocregion <name>` after it. Regions can overlap.
3. Add a test in `documentation/samples/test/`.
4. On the page, put the line `<!-- sample: <file>#<name> -->` before the code block, with the file relative to
   `documentation/samples`.
5. Copy the region into the block. The check removes the marks of other regions and the indent that each line of
   the region has.

<!-- sample: lib/concepts/checked.dart#describe -->
```dart
/// Gives a text for the [result] of [parsePort].
String describe(Checked<int> result) => switch (result) {
  Pass(:final value) => 'port $value',
  Fail(:final issues) => 'issues: ${issues.map((issue) => issue.code).join(', ')}',
};
```

`dart run tool/check_docs.dart` fails if the block is not equal to the region. To change a sample, change the
file, run its test, and copy the region to the page again.

A block that is not Dart, such as a shell command, YAML or an HTTP response, has no source file. Keep it short, and
check it by hand when the behaviour changes.

### Samples in a README

The root `README.md`, and the `README.md` and `example/README.md` of each package, follow the same rule, because
pub.dev shows them. Each block with the language `dart` needs a sample mark, and the check fails for a Dart block
with no mark. A sketch with `…` is not a sample: make the code compile, or write the block in prose.

In a README, the file of the mark is relative to the README, not to `documentation/samples`. For example, the
README of `cadence_aws` has `<!-- sample: ../../documentation/samples/lib/packages/cadence_aws.dart#paging -->`.

The samples of the package READMEs are in `documentation/samples/lib/packages/<package>.dart`, with one region for
each block. A sample that needs `cadence_test`, or that declares a class with no doc comment, is in
`documentation/samples/test/packages/`. A README can also take a region of a Dart file of its own package, for
example `example/fake_pattern.dart` of `cadence_test`. A sample that needs types of an app defines small types of
its own.

## When cadence changes

A `feature` or `fix` piece that changes documented behaviour updates the page in the same piece. Search `documentation/` for the names that the piece changes. If a sample changes, change its file
and its test, then the page. A `doc` piece changes no code.

## The checks

Run these at the root of the repository before you stop:

```sh
dart run tool/check_docs.dart   # links, anchors, indexes, samples, the generated pages and the API docs
dart analyze                    # builds each sample
dart test documentation/samples # tests each sample
dart run tool/check_ste.dart    # warns about comments that do not obey some STE rules
```

`tool/check_docs.dart` reads each page in `documentation/`, the root `README.md`, the `README.md` of each package
and example, and the `example/README.md` of each package, which pub.dev shows in its Example tab. It fails, with the file and the line, when:

- a relative link names no file or folder;
- a `#anchor` names no heading or `<a id>` of its file;
- a page is in no index;
- a sample is not equal to its region;
- a Dart block of the root `README.md`, or of a README of a package, has no sample mark.

It also fails when a page that the code makes is not equal to the code, for example
[the issue kinds](../reference/issues.md). Do not change such a page. After a change to the code, run
`dart run tool/gen_reference.dart` to write the pages again.

It also checks the API documentation of each package in `packages/`:

- `analysis_options.yaml` turns on the lint `public_member_api_docs`, so `dart analyze` fails for a public member
  with no doc comment;
- no file in a `lib` folder turns off that lint with an `ignore`;
- `dart doc --dry-run` gives no warnings and no errors, for example for a `[name]` in a doc comment that names
  nothing.

`dart doc` runs for each package and takes approximately one minute. To check only the pages while you write, give
`--no-dartdoc`. Run the full check before you stop.

### The STE check

`tool/check_ste.dart` reads the `///` and `//` comments of `packages/*/lib`, `tool` and `documentation/samples/lib`,
and the `#` comments of the YAML files there. `task analysis` runs it. It warns about:

| Rule | Example |
|---|---|
| A contraction | "don't", "it's" |
| A phrasal verb, at the start of a sentence or after a subject | "Turns off", "it can find out" |
| "an other" | Write "another" |
| A descriptive sentence over 25 words, or an instruction over 20 words | An instruction starts with a verb such as "Give" or "Use", after a condition if it has one |
| A literal reason of `Because` with no capital letter at the start or no period at the end | `Because('the cursor is not signed')` |

The check skips code spans, quotations, links, URLs, fenced code, `// ignore:` lines and `.g.dart` files. A reason
can start in lowercase after a `name: ` prefix. The list of phrasal verbs is `phrasalVerbs` in
`tool/src/ste_rules.dart`.

The check gives warnings only: it writes the count of each rule and the first 10 warnings of each, and its exit code
is 0. Give `--all` to list each warning, and `--strict` to fail on a warning.
