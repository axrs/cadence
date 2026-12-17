# `cadence.yaml`

The configuration of a service for the `cadence` command. It names the function that builds the app, the roots of
the commands, and the settings of the environments.

`cadence create` writes the file. Each command reads it from the current folder, except `create`, `add`, `explain`,
and `trace` with no `--env`. If the file has a problem, the command writes each issue at its path, for example
`/roots/tooling`, and the exit code is 78.

## A full file

```yaml
app: package:notes_service/app.dart#buildNotesApp
roots:
  tooling: package:notes_service/roots.dart#toolingRoot
  dev: package:notes_service/roots.dart#devRoot
auth:
  dev: package:notes_service/roots.dart#devAuthenticator
  local: package:notes_service/roots.dart#localAuthenticator
environments:
  staging: { traces: s3://notes-traces/staging, region: ap-southeast-2 }
  prod: { traces: s3://notes-traces/prod, region: ap-southeast-2, queues: notes-prod, outbox: notes-prod-outbox }
indexes:
  ListNotes: { table: notes, columns: { id: note_id } }
lambda:
  functions:
    public: [GetNote, ListNotes]
    api: '*'
```

A function reference has the form `package:<package>/<path>.dart#<function>`. The name can also be a static member
of a class, for example `ShopConfig.contract`. A key that this page does not name is an issue.

## Keys

| Key | Required | What it is |
|---|---|---|
| `app` | Yes | The function that builds the app from a root, for example `(NotesRoot root) => Checked<App>`. It can be `async` and give a `Future<Checked<App>>`, for example to load the messages of the languages. Each runtime uses the same function |
| `roots.tooling` | Yes | The function that makes the root of `check`, `routes`, `openapi`, `contracts`, `jobs`, `infra` and `invoke`. It must do no I/O: give it fakes |
| `roots.dev` | No | The function that makes the root of `cadence dev`, for example with local stores or Postgres |
| `auth.dev` | No | The function that gives the authenticator of `cadence dev` from the dev root, and of `cadence mock` from the tooling root. Without it, each caller is anonymous, and a route that requires authentication answers `401` |
| `auth.local` | No | The function that gives the authenticator of `cadence dev --auth local` from the dev root and the `LocalIssuer` |
| `config` | No | The `ConfigContract` of the environment variables of the app, for `cadence config`. It can name a value, a getter or a function with no arguments, for example `package:shop_service/shop_config.dart#ShopConfig.contract` |
| `environments.<name>` | No | The settings of an environment for `--env <name>`. Each setting is a text |
| `indexes.<Endpoint>` | No | The table and the columns of the sorts of an endpoint, for `cadence routes --indexes --sql` |
| `lambda.functions` | No | The layout of the Lambda functions for `cadence infra export` |
| `namespace` | No | The name that takes the place of `cadence` in the issue codes of the framework (`notes.not_found`), the OpenAPI and AsyncAPI extensions (`x-notes`) and the debug header (`notes-debug`). A lowercase letter, then lowercase letters, digits or `_`. Leave it out: the app gives its namespace in `App.build(namespace:)`, and each build records it in `.dart_tool/cadence/namespace`. `cadence trace`, `explain` and `explorer --env` do not build the app, so they read that record, or use `cadence` if there is none. If you give the key, it comes first, and `cadence check` fails if it differs from the app |

## Environments

| Setting | Used by | What it is |
|---|---|---|
| `traces` | `trace --env`, `explorer --env` | The trace store, as `s3://<bucket>/<prefix>` |
| `region` | Each command with `--env` | The AWS region. It replaces `AWS_REGION` |
| `queues` | `job --env` | The prefix of the names of the queues: the `name` of the infrastructure module |
| `suffix` | `job --env` | The end of the names of the queues: the `suffix` of the infrastructure module. Leave it out if the module has no suffix |
| `outbox` | `outbox --env` | The name of the DynamoDB table of the outbox |

The credentials come from the AWS variables of the environment of the process, not from the file.

## Indexes

```yaml
indexes:
  ListNotes: { table: notes, columns: { updatedAt: updated_at, id: note_id } }
```

Each key is an endpoint name. A sort field with no column uses its name in snake case: `createdAt` gives
`created_at`. See [pagination](../guides/pagination.md).

## Lambda functions

Each key is the name of a function, and its value is a list of endpoint names, or `'*'` for each route that no
other function has. Without `lambda.functions`, one function serves each route. `cadence infra export` checks that
each name is an endpoint, that no endpoint is in two functions, and that each route has a function. See
[deploying to AWS Lambda](../runtimes/lambda-deploy.md#the-layout).
