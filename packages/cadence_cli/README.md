# cadence_cli

The `cadence` command. It reads `cadence.yaml` at the root of a service, and runs its commands against the app: the
checks, a local server, the tooling of contracts and clients, jobs, traces and deployment. This package is part of
cadence 0.1, a pre-release.

## What it does

- **Check and serve.** `cadence check` lists each issue of `App.build`, the lints and the contract snapshots.
  `cadence dev` serves the app on a local machine, and reloads it when the code changes.
- **Make.** `cadence create` makes a project, and `cadence add job` and `cadence add webhook` add code to it.
- **Contracts and clients.** `cadence routes`, `cadence contracts`, `cadence openapi` and `cadence diff`.
- **Requests.** `cadence explain` shows the path of a request through the diagram, `cadence trace` and
  `cadence explorer` show the traces, and `cadence token` writes a token for a local server.
- **Jobs, the outbox and webhooks.** `cadence job`, `cadence outbox` and `cadence webhook send`.
- **Deployment.** `cadence infra export` writes the CDK or Terraform code of the functions, and `cadence invoke`
  runs a Lambda event through the app on a local machine. `cadence upgrade` changes the code of a service for a new version of cadence.

## Install

The package is not on pub.dev yet. Until it is, activate the command from a checkout of the cadence repository
(see [Installation](../../documentation/getting-started/installation.md)):

```sh
dart pub global activate --source path packages/cadence_cli
```

When the package is on pub.dev, use `dart pub global activate cadence_cli`.

## Example

`cadence.yaml` names the app function and the roots of the service:

```yaml
# cadence.yaml
app: package:shop_service/app.dart#buildShopApp
roots:
  tooling: package:shop_service/roots.dart#toolingRoot
  dev: package:shop_service/roots.dart#devRoot
auth:
  dev: package:shop_service/roots.dart#devAuthenticator
  local: package:shop_service/roots.dart#localAuthenticator
```

[example/README.md](example/README.md) has one more example.

## Details

The app function has the shape `(R root, {required Authenticator<D> auth, SecurityPolicy security})`.

Run `dart run cadence_cli:cadence check` at the root of the service. The check builds the app with the tooling
root, lists every issue of `App.build`, and compares the contract snapshots in `test/contracts` with the app. The
exit code is 0 for no issues, 1 for issues, and 78 for a configuration error. The service needs `cadence_test` as a
dev dependency.

Run `dart run cadence_cli:cadence routes` to list the routes of the app as a table. Add `--json` for JSON, and
`--anonymous` for only the routes that an anonymous caller can call.

Run `dart run cadence_cli:cadence dev` to serve the app on `localhost:8080` with the dev root, the authenticator of
`auth.dev` and `SecurityPolicy.relaxed()`. Add `--port 9000`, or set `PORT`, for a different port. Press Ctrl+C to stop the server.

When a Dart file of the service changes, `cadence dev` reloads the code, and builds the app again with a new dev
root. Thus the data of a root in memory starts again. If the app does not build or the code does not compile,
`cadence dev` writes the issues, and the old app continues to serve. If the VM cannot reload a change, the server
starts again.

Add `--auth local` to use the authenticator of `auth.local` with a local token issuer. Then
`dart run cadence_cli:cadence token --sub usr_publisher --scope products:write` writes a token for it.

If the app has jobs, `cadence dev` runs them in the same process. Add `--clock-speed 60` to make a minute pass in
each
second. Then the runner calls the dev root as `devRoot(clock: clock)`, so the stores use the same clock.

## Its place in the packages

- It depends on most cadence packages, because its commands use them, and on `analyzer` and `vm_service`.
- A service does not import it. Activate it as a command, or run it with `dart run cadence_cli:cadence`.

`dart run tool/check_imports.dart` checks the rules of the packages. See
[Packages](../../documentation/reference/packages.md).

## Documentation

- [The CLI reference](../../documentation/reference/cli.md) and [cadence.yaml](../../documentation/reference/cadence-yaml.md)
- [Getting started](../../documentation/getting-started/README.md)
