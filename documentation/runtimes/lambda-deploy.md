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
cadence build lambda                  # writes build/function.zip
cadence build lambda --arch x64       # for a function on x86_64, in a template of your own
cadence build lambda --out dist/api.zip
```

The Dart SDK compiles for Linux from macOS, Windows or Linux. The handler setting of the function is not used.

Lambda runs `bootstrap` only if the zip gives it the Unix mode of a program. `cadence build lambda` writes the mode
`0755` on each operating system. Do not make the zip with `Compress-Archive` or the compressed folders of Windows,
or with a CDK folder asset on Windows: these zips have no Unix mode, and each request of the function then fails.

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
has a function. A function serves at most one socket endpoint, because a WebSocket API has no path. A Lambda
authorizer attaches to route keys, so put the public routes in their own function. See [layouts](lambda.md#layouts).

## Export

```sh
cadence infra export --format cdk          # writes infra/cadence.infra.json and infra/cadence_infra.ts
cadence infra export --format terraform    # also writes infra/cadence_infra.tf and the two policies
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
  env: 'prod',
  name: 'notes',
  environment: { DATABASE_URL: databaseUrl },
});
```

| Prop | Default | What it does |
|---|---|---|
| `code` | None | The zip, or a folder, with `bootstrap` |
| `env` | None, necessary | The environment of the deploy, for example `prod`. Each resource that takes tags gets the tag `env` |
| `authorizer` | None | The authorizer of the routes that require authentication. Without it, the app authenticates each request |
| `memorySize` | 256 | The memory of each function, in MB |
| `timeout` | 29 seconds | The timeout of each HTTP function. 29 seconds is the limit of the HTTP API |
| `environment` | None | More variables of each function |
| `name` | None | The prefix of the names of the queues. `cadence job --env` finds the queues by it |
| `suffix` | None | The end of the names of the queues: `<name>-<queue>-<suffix>`. It needs `name` |
| `secrets` | None | The secrets of Secrets Manager, by the name of an environment variable. Each function gets the variable with the ARN, and can read the secret |
| `parameters` | None | The paths of SSM Parameter Store, by the name of an environment variable. Each function gets the variable with the path, and can read each parameter of the path |
| `parameterKeys` | None | The KMS keys of the SecureString parameters, if they are not the AWS managed key |
| `socketStage` | `live` | The name of the stage of each WebSocket API |
| `disableExecuteApiEndpoint` | `false` | If `true`, the HTTP API and each WebSocket API refuse the requests to their default address. See [the default address](#the-default-address) |
| `socketCallbackUrls` | The default address | The callback URL of a WebSocket API, by the name of its socket endpoint |

## Terraform

```hcl
module "notes" {
  source     = "./infra"
  name       = "notes"
  env        = "prod"
  lambda_zip = "build/function.zip"
  tags       = { project = "notes", owner = "team-a" }
}
```

The variables are `name`, `env`, `suffix`, `lambda_zip`, `authorizer_id`, `authorization_type` (`JWT` or `CUSTOM`),
`memory_size`, `timeout`, `environment`, `secrets`, `parameters`, `kms_key_arns`, `socket_stage`,
`disable_execute_api_endpoint`, `socket_callback_urls` and `tags`. The output `api_endpoint` is the URL of the API,
and `socket_endpoints` gives the URL of each WebSocket API.

### Routes

Each route key gets one route of API Gateway. Two versions of an endpoint can have one route key, for example
`GET /formats/version`. If their authentication or their scopes differ, the route has no authorizer, and the app
checks each version. If the app reads the version from the path (`VersionSource.path`), each route also gets a copy
with the version first: `GET /{cadenceVersion}/formats/version`. Both templates read these routes from the export.

### Queues

The event source of each queue runs at most `concurrency` jobs of the queue at the same time, from
`QueueOptions(concurrency:)`. Lambda accepts a value from 2 to 1000, so a concurrency of 1 becomes 2. To run one job
at a time, also give the reserved concurrency 1 to the function of the jobs. That limit applies to each queue of the
function.

### Names

The module names each resource `<name>-<part>`. The part tells what the resource is for:

| Resource | Name |
|---|---|
| The role of the functions | `<name>-lambda` |
| A function of `lambda.functions` | `<name>-<function>`, for example `notes-api` |
| The function of the jobs | `<name>-jobs` |
| The HTTP API | `<name>` |
| A WebSocket API | `<name>-<endpoint>`, for example `notes-Chat` |
| The table of the connections | `<name>-connections` |
| A job queue, and its dead-letter queue | `<name>-<queue>` and `<name>-<queue>-dead` |
| The role of the schedules, and a schedule | `<name>-scheduler` and `<name>-<job>` |

The variable `suffix` is optional. With a suffix, each name ends with `-<suffix>`: `notes-api-dev`, and the HTTP API
`notes-dev`. Thus two deploys of the same app can be in one account. The variable `env` is necessary. It does not
change the names. It goes into the tags.

The export refuses the names that AWS does not accept, and lists each of them:

- Two queues that get the same name or the same variable, for example `a.b` and `a-b`, or `mail` and `mail-dead`.
- With Terraform, a function with the name `jobs`, if the app has queues or schedules.
- With Terraform, a scheduled job with a character that is not a letter, a digit, `.`, `_` or `-`, for example a space.

### Tags

The module puts `tags` and the tag `env = <env>` on each resource that takes tags: the roles, the functions, the APIs
and their stages, the queues, the event sources of the queues and the table of the connections. The schedules of
EventBridge Scheduler do not take tags. To give the same tags to each resource of your own configuration too, use
`default_tags` in the provider `aws` instead.

### The policy to deploy

`deploy_policy.json` is the IAM policy that a user or a pipeline needs to apply and destroy the module. Give the
`name` of the module to the export, so that the policy gives access only to the resources with that prefix:

```sh
cadence infra export --format terraform --name notes --suffix dev
```

With `--suffix`, the policy gives access only to the names that end with `-<suffix>`. Give the same `suffix` to the
module. Without `--name`, the policy gives access to the resources with each name. The policy has a statement only for
the parts that the app has: queues, schedules and sockets. It also lets the user:

- tag each resource, and read its tags;
- list the resources, for example with `tag:GetResources` to find each resource with a tag;
- delete the log groups `/aws/lambda/<name>-*` that Lambda makes, or `/aws/lambda/<name>-*-<suffix>`. Terraform
  does not delete them.

The user of the policy can make a role and put a policy on it. Without a limit, the user could give a role more access
and run a function with that role. Thus the policy makes or changes a role only if the role has the permissions
boundary `<name>-boundary`, or `<name>-boundary-<suffix>`. The boundary is the most access that a role of the module
can get. The export writes it to `boundary_policy.json`. Before the first deploy:

1. Make `boundary_policy.json` as a managed policy with the name `<name>-boundary`, or `<name>-boundary-<suffix>`.
2. Give its ARN to the variable `permissions_boundary` of the module.

```hcl
module "notes" {
  source               = "./infra"
  name                 = "notes"
  env                  = "prod"
  suffix               = "dev"
  lambda_zip           = "${path.root}/function.zip"
  permissions_boundary = "arn:aws:iam::123456789012:policy/notes-boundary-dev"
}
```

The boundary lets the functions write their logs, use the queues and the table with the prefix, send to the clients
of a WebSocket API, and read each secret and parameter. If the functions use other resources, for example a table or
a bucket of the app, add them to the boundary too. The policy to deploy cannot change the boundary. Without
`--name`, the policy accepts each managed policy with a name that ends with `-boundary`, so give `--name`.

The policy lists each action that Terraform uses, so a review can approve it. For a shorter policy, add
`--wildcard-policy`: each statement then gives all the actions of its service, for example `sqs:*`, still only for
the resources with the prefix. The statements of the roles stay exact: with `iam:*`, a user could remove the boundary
of a role, and thus get more access. The statements of the APIs and of all resources (`*`) also stay exact.

AWS gives an API and an event source of a queue a random id, so their ARNs do not have the prefix. The policy limits
them in other ways:

- A change of an event source needs a function with a name of the module.
- The update and the delete of an API need an API with a name of the module.
- AWS has no such condition for the routes, the integrations and the stages of an API. Thus the policy can change
  these parts of each API in the account. If that is a problem, deploy to an account of its own.

For a region of China or of GovCloud, give `--partition aws-cn` or `--partition aws-us-gov`, because the ARNs of the
policies have the partition. The module and the construct find the partition themselves.

The policy is not for the state of Terraform. If the state is in S3, also give access to its bucket.

## The default address

AWS gives the HTTP API and each WebSocket API a default address: `<api-id>.execute-api.<region>.amazonaws.com`. It
stays open when the app has custom domains, so a client can go past a domain and its limits. To close it, set
`disable_execute_api_endpoint`, or `disableExecuteApiEndpoint` in CDK. The default is `false`.

A function sends to a socket through the callback URL in `AWS_ENDPOINT_URL_APIGATEWAYMANAGEMENTAPI`, which is the
default address with the stage. When that address is off, give the custom domain of each WebSocket API instead, by
the name of its socket endpoint:

```hcl
module "notes" {
  source     = "./infra"
  name       = "notes"
  env        = "prod"
  lambda_zip = "build/function.zip"

  disable_execute_api_endpoint = true
  socket_callback_urls         = { Chat = "https://live.example.com" }
}
```

```ts
new CadenceInfra(this, 'Notes', {
  code: lambda.Code.fromAsset('build/function.zip'),
  env: 'prod',
  disableExecuteApiEndpoint: true,
  socketCallbackUrls: { Chat: 'https://live.example.com' },
});
```

- The URL of a custom domain has no stage. If the API mapping of the domain has a key, add it:
  `https://live.example.com/<key>`.
- Each key of the map must be a socket endpoint of the export. Each template refuses another key.
- The templates do not make the domain names or their API mappings.

Turn the option on only after the custom domains operate. Without them, no client can connect. After the change,
send a request to the default address, and send a message to an open socket: the first must fail, and the second
must arrive. This option has no deploy test in the repository yet, because the test needs a domain name.

## Secrets and parameters

The app reads its configuration at the start with `SecretsManagerSource` and `ParameterStoreSource` (see
[Configuration](../guides/configuration.md#aws-lambda)). The ARN of a secret is different in each environment, so
give it to the template, not to `cadence.yaml`:

```hcl
module "notes" {
  source     = "./infra"
  name       = "notes"
  env        = "prod"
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
- The repository has two deploy tests in `examples/aws_deploy`. One applies the Terraform module with only
  `deploy_policy.json` and `sqs:SendMessage`, and the boundary `cadence-deploy-boundary`. The other deploys a CDK
  stack with the construct. Each checks an HTTP route, a socket and a job, then deletes every resource. They run
  only if `CADENCE_AWS_DEPLOY=1` and `CADENCE_TERRAFORM` or `CADENCE_CDK_NODE_MODULES` are set.

## Limits

- The templates make an HTTP API (API Gateway payload 2.0). For a REST API or a load balancer, use the JSON export
  with your own template.
- The templates do not make the database, the secrets, the parameters or the domain name. They give the functions
  the permission to read the secrets and the parameters that you name.
- The templates keep the default address of each API open, unless you [turn it off](#the-default-address).
