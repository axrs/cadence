# Installation

Install the Dart SDK and the `cadence` command, and check that they work.

## The Dart SDK

cadence needs Dart 3.11 or later. Each cadence package and each project of `cadence create` says
`sdk: ^3.11.0`. Install Dart from [dart.dev](https://dart.dev/get-dart), or use the SDK of Flutter. Then check the
version:

```sh
dart --version
```

If the Dart is older, `cadence create` stops before it writes a file, and tells the version that it found.

## The cadence command

The cadence packages are not on pub.dev yet. Until they are, install the command from a checkout of the cadence
repository. The pages of this section use the folder `~/cadence` for the checkout:

```sh
git clone https://github.com/axrs/cadence ~/cadence
cd ~/cadence
dart pub get
dart pub global activate --source path packages/cadence_cli
```

`dart pub global activate` puts the command `cadence` in the `bin` folder of the pub cache. If your shell cannot
find `cadence`, add that folder to your `PATH`. `dart pub global activate` gives the folder when it is not on the
path.

When the packages are on pub.dev, this is one command:

```sh
dart pub global activate cadence_cli
```

The pages write commands for a POSIX shell. If you use PowerShell, write `$HOME/cadence` in place of `~/cadence`, and
see [Commands in PowerShell](#commands-in-powershell) for the other differences.

## Check it

```sh
cadence --help
```

The command lists its commands, from `add` to `webhook`, with their options. The
[CLI reference](../reference/cli.md) describes each one.

## Which packages do I need

Every service depends on `cadence` and `cadence_contract`, and on `cadence_test` as a dev dependency.
`cadence create` writes these and the package of its runtime into `pubspec.yaml`. Add the other packages for what
the service does:

| Use case | Packages | Page |
|---|---|---|
| Serve on a local machine or in a container | `cadence_shelf`; or `cadence_server` with no web framework; or `cadence_relic` | [shelf](../runtimes/shelf.md), [cadence_server](../runtimes/server.md), [relic](../runtimes/relic.md) |
| Serve on AWS Lambda | `cadence_lambda` | [AWS Lambda](../runtimes/lambda.md) |
| Serve from a dart_frog project | `cadence_dart_frog` | [dart_frog](../runtimes/dart-frog.md) |
| Keep data in Postgres | `cadence_sql` | [Units of work](../concepts/units-of-work.md) |
| Keep data in SQLite | `cadence_sqlite` | [SQLite](../runtimes/sqlite.md) |
| Keep data in DynamoDB, and files on S3 | `cadence_aws` | [DynamoDB, S3 and EMF](../runtimes/aws.md) |
| Take uploads | `cadence_uploads`; `cadence_aws` for S3 | [Uploads](../guides/uploads.md) |
| Take or send webhooks | `cadence_webhooks`; `cadence_sql` or `cadence_aws` for the stores of outgoing webhooks | [Webhooks](../guides/webhooks.md), [outgoing webhooks](../guides/outgoing-webhooks.md) |
| Authenticate callers with JWT, OIDC, API keys or HTTP Basic | `cadence_auth` | [Authentication](../guides/authentication.md) |
| Test handlers and contracts | `cadence_test` (dev); `cadence_test_gen` (dev) for generated `Mk` and `Fake` classes; `cadence_lambda_test` (dev) to test on AWS Lambda; `cadence_treble_test` (dev) to test a treble client | [Testing](../testing/README.md) |
| Run the `cadence` command | `cadence_cli`, activated as a global command, not a dependency | [CLI reference](../reference/cli.md) |

[The package reference](../reference/packages.md) lists every package, with the codecs (`cadence_cbor`,
`cadence_xml`), the messages (`cadence_slang`), telemetry (`cadence_otel`), lints (`cadence_lints`), the contract
generator (`cadence_contract_gen`) and the treble bridge (`cadence_treble`).

## Add a package of cadence

A package goes in the `pubspec.yaml` of the service, with its version:

```yaml
dependencies:
  cadence_sqlite: ^1.0.0
```

Until the packages are on pub.dev, pub must also know where they are. Give a path to your checkout in
`pubspec_overrides.yaml`, next to the `pubspec.yaml` at the root of the project:

```yaml
dependency_overrides:
  cadence:
    path: /home/ana/cadence/packages/cadence
  cadence_contract:
    path: /home/ana/cadence/packages/cadence_contract
  cadence_sqlite:
    path: /home/ana/cadence/packages/cadence_sqlite
```

Then run `dart pub get`.

- **A project of `cadence create --cadence-path`** has this file already. Add only the new package.
- **Each package of cadence needs a path**, also one that another package uses. If one is missing, `dart pub get`
  fails with `could not find package` and its name. [The package reference](../reference/packages.md) lists the
  dependencies of each package.
- **A `path:` in `dependencies` is not enough.** The packages depend on each other by version, so pub refuses to mix
  the two with `version solving failed`.
- Git ignores the file in a project of `cadence create`. Do the same in your own project, because the paths are the
  paths of your machine.

When the packages are on pub.dev, delete the file. Then `dart pub add cadence_sqlite` adds a package.

## Commands in PowerShell

The pages write commands for a POSIX shell, such as bash or zsh. In PowerShell, change these parts:

| POSIX shell | PowerShell |
|---|---|
| `~/cadence` as an argument | `$HOME/cadence` |
| `PORT=8081 cadence dev` | `$env:PORT = '8081'; cadence dev`. The variable stays set until you close the shell or run `Remove-Item Env:PORT` |
| `curl -i …` | `curl.exe -i …`. In Windows PowerShell 5, `curl` is a different command |
| A backslash at the end of a line | A backtick, or one long line |
| `command &` | Run the command in a second terminal |
| `-d '{"title": "Milk"}'` | The same in PowerShell 7.3 or later. In an earlier version, write the body to a file, and give `-d '@body.json'` |

## Next

[The first service](first-service.md): make a service, serve it, and send it requests.
