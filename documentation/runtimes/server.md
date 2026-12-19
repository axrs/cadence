# Running on cadence_server

Serve a cadence app straight from `dart:io`, with no shelf and no web framework around it. `serveCadence`
runs the app in several worker processes under one supervisor, so the service uses more than one core.

## When to use it

| You want | Use |
|---|---|
| One long-lived program on a VM or in a container, on more than one core | `serveCadence` |
| One process, with the job workers, the outbox relay or an admin port in the same process | [`serveShelf`](shelf.md) |
| A server in a test | `ServerWorker.start`, one worker in the test process |
| A new service that starts on `cadence_server` | `cadence create <name> --runtime server` |

A Dart isolate runs on one thread. A worker process is a full Dart VM, so the workers do not share memory.

## Setup

Call `serveCadence` from `main`, and give it the arguments of `main`:

<!-- sample: ../samples/lib/runtimes/server.dart#main -->
```dart
/// Serves the notes in worker processes under one supervisor. Call it from `main`, with the arguments of `main`.
///
/// `PORT` gives the port, and `WORKERS` gives the number of workers. The default is one worker for each processor.
Future<void> serveNotesOnServer(List<String> args) => serveCadence<NotesDeps, NotesDeps>(
  () async => buildNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')}))),
  port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
  workers: int.tryParse(Platform.environment['WORKERS'] ?? ''),
  args: args,
);
```

```text
Worker 0 started with the pid 4120.
Worker 0 listening on http://127.0.0.1:52011
Listening on http://127.0.0.1:8080
Worker 1 started with the pid 4136.
Worker 1 listening on http://127.0.0.1:52014
```

Worker 0 also writes the route listing before its `listening` line.

## The supervisor and the workers

One program has two roles:

- **The supervisor** is the program that you start. It starts each worker with the same executable and script,
  and the variable `CADENCE_WORKER=<n>`. It does not build the app.
- **A worker** is a process with `CADENCE_WORKER`. It builds its own app with the function that you give, and
  serves it. Its roots, pools and connections are its own.

A compiled program (`dart compile exe`) starts its workers from itself, with no script.

| Event | What the supervisor does |
|---|---|
| The app does not build in worker 0 | Writes the issues once, and exits with the code 78. It does not start the worker again |
| The port does not open | Exits with the code 1 |
| A worker exits | Writes the exit code, and starts the worker again after 100 ms. The wait doubles each time, up to 30 seconds. A worker that runs for one minute resets the wait. The other workers continue to serve |
| `SIGINT` or `SIGTERM` | Closes the public port, sends `SIGTERM` to each worker, and waits for `shutdownTimeout` (10 seconds). Each worker lets its open requests finish, closes its WebSockets with `1001`, waits for the `onClose` of each one, and drains its after-response work. The supervisor kills each worker that still runs at the limit, and exits with the code 0 |
| The supervisor ends for any reason, also a kill | Each worker stops, because the supervisor holds its standard input |

Windows has no `SIGTERM`, so there the supervisor stops each worker at once.

## Options

The three adapters of `dart:io` (`cadence_shelf`, `cadence_relic` and `cadence_server`) export the same names: all
of `cadence_io`, such as `ClientIp`, `ServerTimeouts` and `configOrExit`, and `AfterResponseQueue`, `JobWorkers`,
`RelayOptions` and `RelayWorker` of `cadence`. Thus a `main` imports one adapter only.

| Option | Default | What it does |
|---|---|---|
| `host`, `port` | `localhost`, 8080 | The public address. `localhost` binds `127.0.0.1`, and the `Listening on` line shows the bound address. In a container, use `InternetAddress.anyIPv4` |
| `workers` | The number of processors | The number of worker processes |
| `portMode` | `PortMode.shared` | How the workers get their connections. See below |
| `clientIp` | `ClientIp.socket()` | The address of the client. Behind a proxy, `ClientIp.fromForwarded(trustedHops:)` |
| `timeouts` | `ServerTimeouts.standard` | The idle time of a kept-alive connection: 60 seconds. See [timeouts](../guides/security.md#timeouts) |
| `shutdownTimeout` | 10 seconds | The time for the open requests and the after-response work at the stop |
| `args` | None | The arguments of `main`. Each worker gets them |

## The port modes

| `portMode` | How | Cost |
|---|---|---|
| `PortMode.shared` | The supervisor listens on the public port, and copies each connection to the next worker, in turn | One public port, on each platform. Each byte goes through the supervisor, which is one thread |
| `PortMode.perWorker` | Worker `n` listens on `port + n`. A load balancer in front, for example nginx or the container platform, spreads the traffic | No copy. You need the load balancer |

In the shared mode, each worker listens on a free loopback port. The supervisor gives the worker the address of
the client first, with a secret that only the supervisor and its workers know. Thus `ClientIp.socket()` in a worker
sees the real client, and a connection that goes to the loopback port of a worker without the secret closes.

<!-- sample: ../samples/lib/runtimes/server.dart#per-worker -->
```dart
/// Serves the notes in four workers on the ports 8080 to 8083, for a load balancer in front. The load balancer
/// is one hop, so the app trusts one `Forwarded` hop for the address of the client.
Future<void> serveNotesPerWorker(List<String> args) => serveCadence<NotesDeps, NotesDeps>(
  () async => buildNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')}))),
  host: InternetAddress.anyIPv4,
  workers: 4,
  portMode: .perWorker,
  clientIp: const ClientIp.fromForwarded(trustedHops: 1),
  args: args,
);
```

## State in a worker

Each worker has its own memory. Keep the state that the workers share in a store: Postgres, DynamoDB, or another
service. A store in memory, a cache in memory and an in-memory rate limit are for each worker. Two requests of one
client can go to two workers, so a client can see two different states of a store in memory.

## How many workers

Measured with the example shop, on a machine with 32 logical processors, JIT, a JSON log line for each request,
and 64 requests at a time from 8 client isolates on the same machine. The rows with 1 and 32 workers come from
[the benchmark of the local servers](benchmark.md). The row with 8 workers comes from an earlier run:

| Server | Requests per second | p50 | p99 |
|---|---|---|---|
| shelf, one isolate | 2,450 | 26.1 ms | 35.7 ms |
| `cadence_server`, 1 worker | 2,882 | 22.2 ms | 30.5 ms |
| `cadence_server`, 8 workers | 3,890 | 16.1 ms | 24.4 ms |
| `cadence_server`, 32 workers | 2,829 | 21.1 ms | 45.9 ms |

- One worker is as fast as shelf: in two runs it was 21 % slower and 18 % faster, inside the noise of the machine.
  The supervisor is one more VM, so the memory is double. Use `cadence_server` for more than one worker.
- More workers help up to a point. The supervisor copies each byte and forwards the log lines of each worker, on
  one thread. With one worker for each processor on a busy machine, the p99 grows.
- Start with fewer workers than processors, and measure. `PortMode.perWorker` takes the supervisor out of the path
  of the bytes.
- Each JIT worker is a full VM of about 430 MiB. A compiled program is smaller.

## TLS

`cadence_server` serves HTTP only. Put a proxy or a load balancer in front for TLS, and trust it with
`ClientIp.fromForwarded(trustedHops:)`, so the app sees the address of the client and `https`.

## Tests

`documentation/samples/test/runtimes_server_test.dart` starts the sample as a program with `PORT=0` and
`WORKERS=2`, waits for both workers, and sends requests through the public port. For the handlers, use `MkApp`: it
needs no server. `ServerWorker.start(app, port: 0)` serves one worker in the test process.

## Limits

- No job workers, outbox relay or admin port in the process. Run them with [`serveShelf`](shelf.md) in their own
  program, or on Lambda.
- No `SO_REUSEPORT`. `dart:io` cannot adopt a socket that is made outside it.
