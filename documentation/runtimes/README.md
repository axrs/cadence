# Runtimes

shelf and containers, AWS Lambda, dart_frog, relic, `cadence_server`, and SQLite.

For: A user who deploys. Back to the [documentation home](../README.md).

## Choose a runtime

| You want | Use |
|---|---|
| To start, or a server in one process | [shelf](shelf.md): the default of `cadence create` |
| One server that uses each processor, with no web framework | [cadence_server](server.md) |
| No server to run | [AWS Lambda](lambda.md) |
| cadence in a dart_frog or a relic app that you have | [dart_frog](dart-frog.md), [relic](relic.md) |

The handlers do not change. Only the `main` changes.

`cadence_shelf`, `cadence_relic` and `cadence_server` export all of `cadence_io`, such as `ClientIp`, `ServerTimeouts`
and `configOrExit`, and `AfterResponseQueue`, `JobWorkers`, `RelayOptions` and `RelayWorker` of `cadence`. Thus a `main`
imports one adapter only.

## Pages

| Page | What it covers |
|---|---|
| [Running on shelf](shelf.md) | `serveShelf` and its options, the shutdown, the admin port, the address of the client behind a proxy, and `toShelf` |
| [Containers and Cloud Run](containers.md) | A native program in a small image, the health checks of an orchestrator, the grace period, Cloud Run and Postgres |
| [Running on AWS Lambda](lambda.md) | The runtime loop, the event formats, and the layouts of functions |
| [Deploying to AWS Lambda](lambda-deploy.md) | The bootstrap zip, the layout in `cadence.yaml`, and `cadence infra export` for CDK and Terraform |
| [DynamoDB, S3 and EMF](aws.md) | The unit of work of DynamoDB, the tables of the stores, uploads and traces on S3, and metrics in EMF |
| [Operating on AWS Lambda](lambda-operate.md) | `cadence invoke`, the logs in CloudWatch, response streaming, the payload limit, and deadlines |
| [Running on dart_frog](dart-frog.md) | `CadenceHost`, mode A with file routes, mode B with a catch-all, and the differences of `shelf_io` |
| [Running on relic](relic.md) | `serveRelic`, `startRelic` in tests, a cadence app inside a `RelicApp`, and the differences from shelf |
| [Running on SQLite](sqlite.md) | `SqliteUnitOfWork` and the write queue, the SQLite stores, paging and filters, and one process for each file |
| [Running on cadence_server](server.md) | `serveCadence`, the supervisor and the workers, the port modes, and how many workers to use |
| [A benchmark of the local servers](benchmark.md) | shelf, relic, dart_frog and `cadence_server` with the same app on one machine, and how to run it again |
