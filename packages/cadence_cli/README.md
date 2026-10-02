# cadence_cli

The cadence command line. It reads `cadence.yaml` at the root of a service, and runs its commands
(`check`, `routes`, `dev`) against the app.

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

The app function has the shape `(R root, {required Authenticator<D> auth, SecurityPolicy security})`.

Run `dart run cadence_cli:cadence check` at the root of the service. The check builds the app with the tooling
root, lists every issue of `App.build`, and compares the contract snapshots in `test/contracts` with the app. The
exit code is 0 for no issues, 1 for issues, and 78 for a configuration error. The service needs `cadence_test` as a
dev dependency.

Run `dart run cadence_cli:cadence routes` to list the routes of the app as a table. Add `--json` for JSON, and
`--anonymous` for only the routes that an anonymous caller can call.

Run `dart run cadence_cli:cadence dev` to serve the app on `localhost:8080` with the dev root, the authenticator of
`auth.dev` and `SecurityPolicy.relaxed()`. Set `PORT` for a different port. Press Ctrl+C to stop the server.

When a Dart file of the service changes, `cadence dev` reloads the code, and builds the app again with a new dev
root. Thus the data of a root in memory starts again. If the app does not build or the code does not compile,
`cadence dev` writes the issues, and the old app continues to serve. If the VM cannot reload a change, the server
starts again.

Add `--auth local` to use the authenticator of `auth.local` with a local token issuer. Then
`dart run cadence_cli:cadence token --sub usr_publisher --scope products:write` writes a token for it.

If the app has jobs, `cadence dev` runs them in the same process. Add `--clock-speed 60` to make a minute pass in each
second. Then the runner calls the dev root as `devRoot(clock: clock)`, so the stores use the same clock.

Status: **pre-release**.
