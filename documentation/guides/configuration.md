# Configuration and secrets

Read the configuration of a service one time at the start, with a contract: the port, the URL of the database, a
password from AWS Secrets Manager. A missing or bad value is an issue, all the issues come at once, and the service
does not start.

## When to use it

Use a `ConfigContract` for each value that a service reads from outside its code: an environment variable, a secret,
a parameter. Without it, an app reads `Platform.environment` by hand, and a bad value fails late, or not at all:
`int.tryParse('80a') ?? 8080` starts the server on port 8080 with no word.

Read the configuration before `App.build`, in `main` or in the root function. Do not read it in a handler.

## Setup

Declare the variables with the rules of a request. Each value is a text, so `Integer` reads `"8080"` as `8080`, and
`Flag` reads `"true"`. `SecretField` makes a `Secret<T>`: its `toString` gives `***`, and an issue does not show its
value. The contract ignores the other variables of the environment.

<!-- sample: ../samples/lib/guides/configuration.dart#contract -->
```dart
/// The values that the notes service reads at the start.
final class NotesConfig {
  /// Makes the configuration.
  const NotesConfig({required this.port, required this.databasePassword, required this.timeout, this.tags = const []});

  /// `PORT`: the port of the server.
  final int port;

  /// `DATABASE_PASSWORD`: a secret. Its `toString` gives `***`, and an issue does not show its value.
  final Secret<String> databasePassword;

  /// `TIMEOUT_MS`: the time limit of a call to the database.
  final Duration timeout;

  /// `TAGS`: a list with commas, for example `a,b`.
  final List<String> tags;

  /// The contract of the variables.
  static const contract = ConfigContract<NotesConfig>(name: 'NotesConfig', read: _read);

  static Checked<NotesConfig> _read(ObjectReader r) {
    final port = r.withDefault('PORT', const Integer(min: 0, max: 65535), 8080);
    final password = r.required('DATABASE_PASSWORD', const SecretField(TextRule(minLength: 8)));
    final timeout = r.withDefault('TIMEOUT_MS', const Integer(min: 1, max: 30000), 2000);
    final tags = r.withDefault('TAGS', const Many(TextRule(minLength: 1), csv: true), const <String>[]);
    return r.build(
      () => NotesConfig(
        port: port.value,
        databasePassword: password.value,
        timeout: Duration(milliseconds: timeout.value),
        tags: tags.value,
      ),
    );
  }
}
```

On a server, `configOrExit` of `cadence_io` (also exported by `cadence_shelf`, `cadence_relic` and
`cadence_server`) gives the configuration, or writes each issue to `stderr` and exits with 78, the exit code of a bad
`App.build`:

<!-- sample: ../samples/lib/guides/configuration.dart#shelf -->
```dart
/// Reads the configuration from the environment, then serves the notes on shelf.
///
/// If a variable is bad, `configOrExit` writes each issue and exits with 78. The server does not start.
Future<void> serveNotesOnShelf() {
  final config = configOrExit(NotesConfig.contract.parse(Platform.environment));
  return serveShelf<NotesDeps, NotesDeps>(
    () async => buildNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')}))),
    port: config.port,
  );
}
```

```text
$ PORT=80a dart run bin/server.dart
The configuration is not correct. Issues: 2.
  - cadence.type_mismatch at /config/PORT
  - cadence.required at /config/DATABASE_PASSWORD
$ echo $?
78
```

## Sources

`loadConfig(contract, sources:)` reads a list of `ConfigSource`s at the same time, merges them in order, and parses the
result with the contract. A later source wins, so give the environment first and a store of secrets after it.

<!-- sample: ../samples/lib/guides/configuration.dart#sources -->
```dart
/// Reads the configuration from the environment and from the secret `NOTES_SECRET_ID` of AWS Secrets Manager.
///
/// The secret is a JSON object, for example `{"DATABASE_PASSWORD": "..."}`. It comes after the environment, so a
/// key of the secret replaces a variable of the same name.
Future<Checked<NotesConfig>> loadNotesConfig(Map<String, String> environment) => loadConfig(
  NotesConfig.contract,
  sources: [
    ConfigSource.environment(environment),
    SecretsManagerSource(environment['NOTES_SECRET_ID'] ?? 'notes/prod', environment: environment),
  ],
);
```

| Source | Package | What it gives |
|---|---|---|
| `ConfigSource.environment(map, prefix:)` | `cadence` | The variables of the map, for example `Platform.environment`. With a prefix, only the variables that start with it, without the prefix |
| `ConfigSource.fixed(map)` | `cadence` | The values of the map, for example in a test |
| `SecretsManagerSource(secretId, variable:)` | `cadence_aws` | One secret of AWS Secrets Manager. A JSON object gives one variable for each key; a text gives the one variable that `variable:` names |
| `ParameterStoreSource.path(prefix, recursive:)` | `cadence_aws` | Each SSM parameter under the path, decrypted. `/notes/prod/PORT` gives `PORT` |
| `ParameterStoreSource.names(map)` | `cadence_aws` | The SSM parameters of a map from the name of a variable to the name of a parameter |

A source of your own implements `ConfigSource`: a `name` and `Future<Checked<Map<String, String>>> read()`.

## AWS Lambda

Read the configuration in `init`. The runtime calls `init` one time for each execution environment. If `init` gives
a `Fail`, the runtime reports each issue to `/runtime/init/error`, and the function takes no invocation.

<!-- sample: ../samples/lib/guides/configuration.dart#lambda -->
```dart
/// Serves the notes on Lambda. `init` reads the configuration one time for each execution environment.
///
/// If the secret is missing, or a value is bad, `init` gives a `Fail`. Then the runtime reports each issue to
/// `/runtime/init/error`, and the function does not take an invocation.
Future<Checked<void>> serveNotesWithSecrets(LambdaRuntime runtime, Map<String, String> environment) => runtime.serve(
  init: () => loadNotesConfig(environment).andThen(
    // A real store opens its connection with `config.databasePassword.value` and `config.timeout`.
    (config) => buildNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')}))),
  ),
  dispatch: Dispatch.byRouteKeyOrPath(),
);
```

The AWS sources call the APIs with SigV4 and the credentials of the role of the function, as `SqsClient` does. They
need no SDK and no Lambda extension. Give the role `secretsmanager:GetSecretValue` on the secret, or
`ssm:GetParametersByPath` and `kms:Decrypt` for the parameters. The templates of `cadence infra export` do this for
you: see [Secrets and parameters](../runtimes/lambda-deploy.md#secrets-and-parameters).

## Options

| Option | Default | What it does |
|---|---|---|
| `ConfigContract(name:, read:)` | None | The name in the description, and the function that reads the variables with an `ObjectReader` |
| `SecretField(rule)` | None | A secret value. The issues, the logs and the traces do not show it |
| `Many(rule, csv: true)` | One item | A list with a comma between the items, for example `TAGS=a,b` |
| `config:` in `cadence.yaml` | None | The contract for `cadence config`, for example `package:notes/config.dart#NotesConfig.contract` |

`cadence config` lists the variables of the contract: the name, the type, required or not, the default, secret or
not, and the rules. `--json` writes them as JSON. See [the `cadence` command](../reference/cli.md#cadence-config).

## Issues and statuses

The issues are at `/config/<variable>`, with the source `internal`. A service with a bad configuration serves no
request, so there is no status.

| Issue | When |
|---|---|
| `cadence.required` | A required variable is missing |
| `cadence.type_mismatch` | A value is not of the type, for example `PORT=80a` |
| `cadence.too_small`, `cadence.too_large` | A value is out of the limits of its rule |
| `cadence.upstream_failed` | A source failed, for example a missing secret or a role with no access. The contract does not report the variables of that source as missing |

## Tests

Parse a map with the contract, or give `loadConfig` fixed sources:

<!-- sample: ../samples/test/configuration_test.dart#test -->
```dart
test('the contract gives the defaults, and every bad variable at once', () async {
  final config = NotesConfig.contract.parse({'DATABASE_PASSWORD': 'correct horse', 'TAGS': 'a,b'}).valueOrNull!;
  expect((config.port, config.timeout), (8080, const Duration(seconds: 2)));
  expect(config.tags, ['a', 'b']);
  expect('${config.databasePassword}', '***');

  final bad = NotesConfig.contract.parse({'PORT': '80a', 'TIMEOUT_MS': '0'});
  expect(bad, isFail(hasIssue(code: 'cadence.type_mismatch', pointer: '/config/PORT')));
  expect(bad, isFail(hasIssue(code: 'cadence.required', pointer: '/config/DATABASE_PASSWORD')));
  expect(bad.issuesOrNull, hasLength(3));
});

test('a later source replaces a variable of an earlier source', () async {
  final config = await loadConfig(
    NotesConfig.contract,
    sources: const [
      ConfigSource.fixed({'PORT': '9000', 'DATABASE_PASSWORD': 'from the environment'}),
      ConfigSource.fixed({'DATABASE_PASSWORD': 'from the secret'}),
    ],
  );
  expect(config.valueOrNull?.databasePassword.value, 'from the secret');
});
```

The test of the Lambda sample reads a secret from the [AWS Emulator](../runtimes/aws.md). The test starts the
emulator in a container, with `AwsEmulatorContainer` of `package:cadence_aws/testing.dart`. If Docker or Podman, or the
image `aws-emulator`, is not on the machine, the test is skipped.

## Limits

- The sources are read one time. A rotated secret or a changed parameter applies at the next start, or the next cold
  start on Lambda. Secrets Manager keeps the previous version valid during a rotation.
- There is no reader of a `.env` file, and no source for GCP Secret Manager or Azure Key Vault.
- A secret of Secrets Manager with binary data and no text fails the source.
- A value applies to the whole process. To change a behavior for some callers, use [feature flags](feature-flags.md).
