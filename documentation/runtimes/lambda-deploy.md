# Deploying to AWS Lambda with CDK or Terraform

Build the bootstrap program, describe the layout of the functions in `cadence.yaml`, and let `cadence infra
export` write what CDK or Terraform needs: the functions, the routes of the HTTP API, the queues and the schedules.

## When to use it

| You want | Use |
|---|---|
| CDK in TypeScript | `cadence infra export --format cdk` |
| Terraform | `cadence infra export --format terraform` |
| Another tool | `cadence infra export --format json`, and read the JSON |

## Build

Compile `bin/bootstrap.dart` for Linux on arm64, and put the program in a zip. Lambda runs it with the custom
runtime `provided.al2023`:

```sh
mkdir -p build
dart compile exe bin/bootstrap.dart -o build/bootstrap --target-os linux --target-arch arm64
cd build && zip function.zip bootstrap
```

The Dart SDK compiles for Linux from macOS, Windows or Linux. The handler setting of the function is not used.

## The layout

`lambda.functions` in `cadence.yaml` maps the name of each function to its endpoints. `'*'` is each route
that no other function has. With no map, one function serves each route:

```yaml
lambda:
  functions:
    public: [GetNote, ListNotes]   # the routes with no authorizer
    api: '*'                       # each other route
```

`cadence infra export` checks the layout: each name is an endpoint, no endpoint is in two functions, and each route
has a function. A function serves at most one socket endpoint, because a WebSocket API has no path. A Lambda authorizer attaches to route keys, so put the public routes in their own function. See
[layouts](lambda.md#layouts).

## Export

```sh
cadence infra export --format cdk          # writes infra/cadence.infra.json and infra/cadence_infra.ts
cadence infra export --format terraform    # writes infra/cadence.infra.json and infra/cadence_infra.tf
```

The command builds the app with the tooling root, so it needs no AWS account. Run it again after each change of
the routes, the jobs or the layout. Do not change the files that it writes.

| The export has | From |
|---|---|
| One function for each function of the layout, with `CADENCE_SERVE=http` | `lambda.functions` |
| One route of the HTTP API for each route key, with the authorizer and its scopes | The routes and their `Access` |
| One SQS queue and a dead-letter queue for each job queue, named `<name>-<queue>` and `<name>-<queue>-dead`. SQS accepts only letters, digits, `-` and `_`, so each other character becomes `-`: the queue `cadence.outbox` is `<name>-cadence-outbox` | The jobs |
| One schedule of EventBridge Scheduler for each scheduled job, to the jobs function with `CADENCE_SERVE=jobs` | `ScheduledJob` |
| The streams and the rate limits of each route | The endpoints |
| One WebSocket API for each socket endpoint, with the routes `$connect`, `$default` and `$disconnect` to its function, a stage (`live` by default), and one DynamoDB table of the connections with `ttl`. The function of the socket gets `CADENCE_SOCKET_ENDPOINT`, the callback URL in `AWS_ENDPOINT_URL_APIGATEWAYMANAGEMENTAPI`, the table in `CADENCE_CONNECTIONS_TABLE`, and the permission to send. With one WebSocket API, each function and the jobs function can also send | `Endpoint.socket` |

A cron expression with values for the day of the month and the day of the week cannot be a schedule of EventBridge.
The command then fails, and names the job.

## CDK

Add the construct to a stack:

```ts
import { CadenceInfra } from '../infra/cadence_infra';

new CadenceInfra(this, 'Notes', {
  code: lambda.Code.fromAsset('build/function.zip'),
  name: 'notes-prod',
  environment: { DATABASE_URL: databaseUrl },
});
```

| Prop | Default | What it does |
|---|---|---|
| `code` | None | The zip, or a folder, with `bootstrap` |
| `authorizer` | None | The authorizer of the routes that require authentication. Without it, the app authenticates each request |
| `memorySize` | 256 | The memory of each function, in MB |
| `timeout` | 29 seconds | The timeout of each HTTP function. 29 seconds is the limit of the HTTP API |
| `environment` | None | More variables of each function |
| `name` | None | The prefix of the names of the queues. `cadence job --env` finds the queues by it |
| `secrets` | None | The secrets of Secrets Manager, by the name of an environment variable. Each function gets the variable with the ARN, and can read the secret |
| `parameters` | None | The paths of SSM Parameter Store, by the name of an environment variable. Each function gets the variable with the path, and can read each parameter of the path |
| `parameterKeys` | None | The KMS keys of the SecureString parameters, if they are not the AWS managed key |

## Terraform

```hcl
module "notes" {
  source     = "./infra"
  name       = "notes-prod"
  lambda_zip = "build/function.zip"
}
```

The variables are `name`, `lambda_zip`, `authorizer_id`, `authorization_type` (`JWT` or `CUSTOM`), `memory_size`,
`timeout`, `environment`, `secrets`, `parameters` and `kms_key_arns`. The output `api_endpoint` is the URL of the API.

## Secrets and parameters

The app reads its configuration at the start with `SecretsManagerSource` and `ParameterStoreSource` (see
[Configuration](../guides/configuration.md#aws-lambda)). The ARN of a secret is different in each environment, so
give it to the template, not to `cadence.yaml`:

```hcl
module "notes" {
  source     = "./infra"
  name       = "notes-prod"
  lambda_zip = "build/function.zip"
  secrets    = { NOTES_SECRET = aws_secretsmanager_secret.notes.arn }
  parameters = { NOTES_PARAMETERS = "/notes/prod" }
}
```

Each function gets the variables `NOTES_SECRET` (the ARN) and `NOTES_PARAMETERS` (the path), and its role gets
`secretsmanager:GetSecretValue` on the secret and `ssm:GetParametersByPath` on the path. The app reads them:
`SecretsManagerSource(environment['NOTES_SECRET']!)`. With a key of your own, give `kms_key_arns`, or
`parameterKeys` in CDK; CDK grants the key of each secret itself. The template does not make the secrets or the
parameters.

## Environments

The operating commands, for example `cadence trace --env prod` and `cadence job retry --env prod`, read
`environments.<name>` in `cadence.yaml`: the trace store, the prefix of the queues, the table of the outbox and the
region. Give each environment the names that the deployment made.

## Tests

- The template has a test that sends an event of API Gateway through the Lambda adapter. See
  [running on AWS Lambda](lambda.md#tests).
- `cadence invoke event.json` gives the event of a file to the app through the Lambda adapter, on your machine.
- `cadence infra export --format json` in a test or a pipeline fails when the layout does not agree with the
  routes.

## Limits

- The templates make an HTTP API (API Gateway payload 2.0). For a REST API or a load balancer, use the JSON export
  with your own template.
- The templates do not make the database, the secrets, the parameters or the domain name. They give the functions
  the permission to read the secrets and the parameters that you name.
