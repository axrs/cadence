# A benchmark of the local servers

How fast each local server of cadence serves the same app on one machine: shelf, relic, dart_frog in modes A and
B, and `cadence_server`. This page describes cadence 0.1, a pre-release.

## The numbers

One run of `benchmark/local_servers.dart` in the example shop, on 2026-12-09:

| Server | Requests per second | p50 | p99 | Maximum | Peak RSS, all processes |
|---|---|---|---|---|---|
| shelf, one isolate | 2,450 (2,605 and 2,294) | 26.1 ms | 35.7 ms | 56.2 ms | 440 MiB |
| relic, one isolate | 2,773 (2,771 and 2,774) | 23.0 ms | 35.1 ms | 56.7 ms | 454 MiB |
| dart_frog mode A, file routes | 2,517 (2,496 and 2,537) | 25.6 ms | 34.4 ms | 50.1 ms | 470 MiB |
| dart_frog mode B, `cadenceApp` | 2,570 (2,549 and 2,591) | 25.1 ms | 34.2 ms | 46.1 ms | 456 MiB |
| `cadence_server`, 1 worker | 2,882 (2,814 and 2,950) | 22.2 ms | 30.5 ms | 80.8 ms | 875 MiB |
| `cadence_server`, 32 workers | 2,829 (3,072 and 2,586) | 21.1 ms | 45.9 ms | 317.6 ms | 14,051 MiB |

| Setting | Value |
|---|---|
| Machine | Windows 11, 32 logical processors |
| Dart | 3.14.2, JIT (`dart run`) |
| App | The example shop, with one JSON log line for each request |
| Request | `GET /products/prd_1`, `200` |
| Load | 64 requests at a time from 8 client isolates, 10 seconds after 3 seconds of warm-up |
| Rounds | 2. The second round runs the servers in the opposite sequence. Each value is the mean, and the requests per second of each round are in brackets |

## What the numbers tell

- **The servers with one process are close.** shelf, relic and dart_frog serve 2,450 to 2,770 requests each
  second, with a p99 of about 35 ms. The difference between two rounds of one server, up to 12 % for shelf, is as
  large as the difference between the servers. Do not choose a server for its speed in this table.
- **The adapter costs little.** dart_frog runs the same `shelf_io` as shelf, plus its router and the provider of
  the app, and is in the same range. Mode A, with one file route for each path, is close to mode B.
- **One `cadence_server` worker is not slower** in this run. In an earlier run, it was about 21 % slower than
  shelf. Thus the copy through the
  supervisor is in the noise of this machine. The memory is double: the supervisor is a second VM.
- **One worker for each processor is too many on one machine.** The client isolates, the supervisor and 32 workers
  share 32 processors, so the p99 and the maximum grow, and the memory is 14 GiB. Eight workers gave 3,890
  requests each second with a p99 of 24 ms in the earlier run. See
  [how many workers](server.md#how-many-workers).

## What the numbers do not tell

- **One machine.** The client and the server share the processors. On a real network, with the client on another
  machine, each server gives more requests each second, and the latency includes the network.
- **One request.** A small `GET` that the shop reads from memory. A request that reads a database waits for the
  database, and the server matters less.
- **JIT only.** A compiled program (`dart compile exe`) starts faster and uses less memory.
- **Only local servers.** Lambda has no local server. On AWS (arm64, 256 MB, an AOT bootstrap), a
  cold start took about 55 ms and a warm invocation 1.4 ms in the function.
- **Rows from one run only.** Two runs on the same machine gave shelf 2,072 and 2,684 requests each second. Compare
  the rows of one run, and run more rounds if two servers are close.

## Run it again

In `examples/shop/shop_service`:

```sh
dart run benchmark/local_servers.dart                  # 2 rounds, about 6 minutes
dart run benchmark/local_servers.dart --rounds 4 --workers 8
```

| Option | Default | What it does |
|---|---|---|
| `--rounds` | 2 | The number of rounds. Each round runs each server one time |
| `--seconds`, `--warmup` | 10, 3 | The time of the load and of the warm-up of each server, in seconds |
| `--concurrency` | 64 | The number of requests at the same time |
| `--clients` | 8 | The number of isolates of the client. One isolate sends about 3,000 requests each second |
| `--workers` | The number of processors | The workers of the last `cadence_server` row |

The runner starts each server in its own process with `benchmark/load.dart`, and stops it before the next. To
measure one server, run `benchmark/load.dart --script <script>`. It also gives the cost of the trace.

