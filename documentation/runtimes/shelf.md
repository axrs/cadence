# Running on shelf

Serve an app with `serveShelf` from `cadence_shelf`: one process, one port, a graceful shutdown, and the admin
routes on a private port.

## When to use it

| You want | Use |
|---|---|
| A server on a machine, a VM or a container | `serveShelf` |
| A running server in a test, or a process that does more than serve | `startShelf`, which gives the `CadenceShelfServer` |
| The app inside a shelf app that you have | `toShelf(app)`, a shelf `Handler` |
| AWS Lambda | [cadence_lambda](../../packages/cadence_lambda/README.md) |

## Setup

```sh
dart pub add cadence_shelf
```

The `main` of the server builds the app and serves it until the platform stops the process:

<!-- sample: ../samples/lib/runtimes/shelf.dart#serve -->
```dart
/// Serves the notes until `SIGINT` or `SIGTERM`. The settings come from the environment of the process.
Future<void> serveNotes(NoteStore store, Map<String, String> environment) => serveShelf(
  () => buildNotes(store),
  host: '0.0.0.0',
  port: int.tryParse(environment['PORT'] ?? '') ?? 8080,
  adminPort: int.tryParse(environment['ADMIN_PORT'] ?? ''),
  clientIp: const ClientIp.fromForwarded(trustedHops: 1),
  shutdownTimeout: const Duration(seconds: 25),
);
```

`serveShelf` writes the route listing, then serves. If the app does not build, it writes each issue to the
standard error and stops the process with the exit code 78, before the port opens. `cadence create --runtime shelf`
makes a project with this `main`.

## Options

The three adapters of `dart:io` (`cadence_shelf`, `cadence_relic` and `cadence_server`) export the same names: all
of `cadence_io`, such as `ClientIp`, `ServerTimeouts` and `configOrExit`, and `AfterResponseQueue`, `JobWorkers`,
`RelayOptions` and `RelayWorker` of `cadence`. Thus a `main` imports one adapter only.

| Option | Default | What it does |
|---|---|---|
| `host` | `localhost` | The address to listen on. `localhost` binds `127.0.0.1`, and the `Listening on` line shows the bound address. Use `0.0.0.0` in a container |
| `port` | 8080 | The port |
| `clientIp` | `ClientIp.socket()` | How the server finds the address of the client. See [behind a proxy](#behind-a-proxy) |
| `adminPort` | None | A second port for the paths under `adminPrefix`. The main port gives `404` for them |
| `adminPrefix` | `/_admin` | The paths of the admin port, for example the routes of `adminRoutes` |
| `timeouts` | `ServerTimeouts.standard` | The idle time of a kept-alive connection: 60 seconds. See [timeouts](../guides/security.md#timeouts) |
| `shutdownTimeout` | 10 seconds | The time that the open work has after `SIGTERM` |
| `jobs` | `false` | Run the workers and the scheduler of the jobs of the app in this process |
| `relay` | None | Run the outbox relay with these `RelayOptions` in this process |

## Shutdown

On `SIGINT` or `SIGTERM`, the server stops in this sequence, in `shutdownTimeout` at most:

1. It stops the new connections.
2. It waits for the requests that are open.
3. It closes each WebSocket with `1001`, and waits for the `onClose` of each one.
4. It waits for the work after the responses, for example the effects after the commit.
5. It stops the jobs and the relay, and waits for the attempts and the batch that started.
6. It closes all connections, and the process stops with the exit code 0.

Make `shutdownTimeout` shorter than the grace period of the platform, so that step 6 occurs before the platform
kills the process. An outbox entry that the relay did not deliver keeps its lease, and a relay claims it again
after the lease.

## Behind a proxy

Behind a load balancer, the address of the socket is the address of the load balancer. The load balancer adds the
address of its peer to `Forwarded` or `X-Forwarded-For`. A client can also write these headers, so only the hops
that you control tell the truth:

| Strategy | Use it when |
|---|---|
| `ClientIp.socket()` | No proxy is in front of the server |
| `ClientIp.fromForwarded(trustedHops: 1)` | One load balancer that you control is in front of the server |
| `ClientIp.fromForwarded(trustedHops: 2)` | A CDN and then a load balancer, both yours |

The strategy reads only one header. The default is `X-Forwarded-For`, which AWS load balancers, nginx, HAProxy and
most CDNs write. If your proxies write `Forwarded` (RFC 7239), give `header: ForwardedHeader.forwarded`. Your proxy
must add to the header that the app reads, or replace it. A client can send the other header, so the app never reads
it.

The same strategy tells whether the client used HTTPS, from `X-Forwarded-Proto`, or from `proto` in `Forwarded`.
The rate limits by IP use this address.

## A running server

`startShelf` takes the same options and gives the `CadenceShelfServer`: its `uri`, its `adminUri`, `stop` and `close`.
Use it in a test, with port 0 for a free port:

<!-- sample: ../samples/lib/runtimes/shelf.dart#start -->
```dart
/// Starts the notes and gives the running server: for a test, or for a process that does more than serve.
Future<Checked<CadenceShelfServer>> startNotes(NoteStore store, {int port = 0, int? adminPort}) =>
    startShelf(() => buildNotes(store), port: port, adminPort: adminPort, out: StringBuffer());
```

## In a shelf app

`toShelf(app)` gives a shelf `Handler`. A `404` or a `405` of the app goes to the next handler of a `Cascade`.
The app can also serve the files of a front end itself, with [`StaticFiles`](../guides/static-files.md) and
`DirectorySource`:

<!-- sample: ../samples/lib/runtimes/shelf.dart#mount -->
```dart
/// Puts the notes in front of a shelf handler of a website. A `404` or `405` of the notes goes to the website.
shelf.Handler withWebsite(SimpleApp<NotesDeps> app, shelf.Handler website) =>
    shelf.Cascade().add(toShelf(app)).add(website).handler;
```

## Tests

<!-- sample: ../samples/test/runtimes_shelf_test.dart#test -->
```dart
test('the admin routes are on their own port, and the main port gives 404 for them', () async {
  final admin = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final adminPort = admin.port;
  await admin.close();
  final server = (await startNotes(NoteStore({'nte_1': const Note('Buy milk')}), adminPort: adminPort)).valueOrNull!;
  addTearDown(server.close);

  expect(await statusOf(server.uri.resolve('/notes/nte_1')), 200);
  expect(await statusOf(server.uri.resolve('/_admin/health')), 404);
  expect(await statusOf(server.adminUri!.resolve('/_admin/health')), 200);
  expect(await server.stop(), isTrue, reason: 'no request was open');
});

test('the proxy that you trust decides the address of the client', () {
  final view = ConnectionView(
    requestedUri: Uri(scheme: 'http', host: 'notes.test', path: '/notes/nte_1'),
    headers: {
      'x-forwarded-for': ['198.51.100.1, 203.0.113.7'],
    },
    socketAddress: '10.0.0.2',
  );
  expect(const ClientIp.socket().addressOf(view), '10.0.0.2');
  expect(const ClientIp.fromForwarded(trustedHops: 1).addressOf(view), '203.0.113.7');
});
```

For the behaviour of each request, test the app with `MkApp`, with no server. See [testing handlers](../testing/handlers.md).
`runAdapterConformance` checks an adapter of your own. See [conformance](../testing/conformance.md).

## Limits

- `toShelf` does not read the `handlerPath` of shelf, so the app does not work under `Router.mount`. Give the routes
  of the app their full path.
- Windows has no `SIGTERM`. There, only `SIGINT` (Ctrl+C) stops the server.
- One process uses one CPU core. For more cores, run more processes or containers behind the load balancer.

## Performance

See [the benchmark of the local servers](benchmark.md): the servers with one process are close.
