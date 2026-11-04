# Containers and Cloud Run

Compile a service to one native program, put it in a small image, and run it where an orchestrator checks its
health: Docker, Kubernetes or Cloud Run. This page describes cadence 0.1, a pre-release.

## When to use it

| You want | Use |
|---|---|
| One image that runs anywhere | The Dockerfile on this page, with `serveShelf` |
| A platform that runs containers and scales them, for example Cloud Run | The same image, with the `PORT` of the platform |
| No server to run | [AWS Lambda](../../packages/cadence_lambda/README.md) |

## Setup

The `main` of the server reads its settings from the environment. A platform gives `PORT`, and the server listens
on each address of the container:

<!-- sample: ../samples/bin/notes_server.dart#main -->
```dart
/// Serves the notes. The platform gives `PORT`. The server listens on each address of the container.
Future<void> main() => serveShelf(
  () => buildNotes(NoteStore({'nte_1': const Note('Buy milk')})),
  host: Platform.environment['HOST'] ?? '0.0.0.0',
  port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
  clientIp: const ClientIp.fromForwarded(trustedHops: 1),
  shutdownTimeout: const Duration(seconds: 8),
);
```

The Dockerfile compiles the server ahead of time in the `dart` image, then copies the program and the runtime files
of that image into an empty image:

```dockerfile
FROM dart:3.14.2@sha256:5785392039a40391f13e9c437676e9801b2457e9345d62d262e00b4ac6c4b591 AS build
WORKDIR /src
COPY . .
RUN dart pub get --enforce-lockfile
WORKDIR /src/documentation/samples
RUN dart build cli --target bin/notes_server.dart --output /out

FROM scratch
COPY --from=build /runtime/ /
COPY --from=build /out/bundle/ /app/
ENV PORT=8080
EXPOSE 8080
USER 65534:65534
ENTRYPOINT ["/app/bin/notes_server"]
```

The full file is [`documentation/samples/container/Dockerfile`](../samples/container/Dockerfile). Build and run it
from the root of the repository:

```sh
docker build -f documentation/samples/container/Dockerfile -t notes .
docker run --rm -p 8080:8080 --read-only --cap-drop=ALL --security-opt=no-new-privileges notes
```

The image has no shell and no package manager, and the server runs as the user and group 65534 (`nobody`), not as
root. The other parts make the container safer:

- The digest after the tag pins the image of the build, so each build uses the same SDK. Change both together.
- `--enforce-lockfile` stops the build if a package does not agree with `pubspec.lock`.
- [`Dockerfile.dockerignore`](../samples/container/Dockerfile.dockerignore) keeps `.env` files and keys out of the
  build.
- `--read-only`, `--cap-drop=ALL` and `--security-opt=no-new-privileges` stop the server from writing to the file
  system of the container, and from getting privileges. In Kubernetes, give `readOnlyRootFilesystem: true`,
  `capabilities: {drop: [ALL]}`, `allowPrivilegeEscalation: false` and `runAsNonRoot: true`.

If a package of the server has native code, as `sqlite3` has, use `dart build cli`, as above: it writes the program
to `bundle/bin` and its native libraries to `bundle/lib`. If no package has native code, `dart compile exe` gives one
program. In a workspace, copy the root `pubspec.yaml` and each package that the server needs before `dart pub get`.

### Time zones

The runtime files of the `dart` image have the certificates of the certificate authorities, `nsswitch.conf` and the
libraries of DNS. Thus TLS and the names of hosts work in the empty image. The image has no data for time zones:

- The local time of the process is UTC. `DateTime.now()` and `toLocal()` give UTC.
- The variable `TZ` has no effect, and gives no error. With `TZ=Australia/Sydney`, the offset is still 0.

cadence uses UTC for responses, logs, traces and stores. A schedule with a zone, for example
`Schedule.cron('0 3 * * *', zone: 'Australia/Brisbane')`, uses `package:timezone`, which has its own data in the
program. Thus [jobs](../guides/jobs.md) run at the correct local time in this image.

If your own code needs a local time, use `package:timezone` as the schedules do. Else copy the data of the build
image into the empty image. It adds about 2 MB:

```dockerfile
COPY --from=build /usr/share/zoneinfo /usr/share/zoneinfo
```

## Health checks

| Check | Path | What it tells |
|---|---|---|
| Liveness | `GET /_admin/ping` | The process answers. It runs no check |
| Readiness | `GET /_admin/health` | Each `HealthCheck` passes, for example the database. `503` if one fails |

Open these two routes with `adminRoutes(open: {AdminRoute.ping, AdminRoute.health})`. See
[metrics and health](../operations/metrics-and-health.md#health-checks). For Kubernetes:

```yaml
livenessProbe:
  httpGet: { path: /_admin/ping, port: 8080 }
readinessProbe:
  httpGet: { path: /_admin/health, port: 8080 }
  periodSeconds: 10
securityContext:
  runAsNonRoot: true
  runAsUser: 65534
  runAsGroup: 65534
  readOnlyRootFilesystem: true
  allowPrivilegeEscalation: false
  capabilities: { drop: [ALL] }
  seccompProfile: { type: RuntimeDefault }
terminationGracePeriodSeconds: 30
```

The image has no shell, so a `HEALTHCHECK` in the Dockerfile cannot run `curl`. Let the orchestrator call the
routes.

## Shutdown

The platform sends `SIGTERM`, waits for a grace period, then kills the process. Make `shutdownTimeout` shorter than
the grace period:

| Platform | Grace period | `shutdownTimeout` |
|---|---|---|
| Cloud Run | 10 seconds | 8 seconds |
| Kubernetes | `terminationGracePeriodSeconds`, 30 by default | 25 seconds |
| Docker | `docker stop -t`, 10 by default | 8 seconds |

See [running on shelf](shelf.md#shutdown) for the steps of the shutdown.

## Cloud Run

Push the image to Artifact Registry, then deploy it:

```sh
docker build -f documentation/samples/container/Dockerfile -t <region>-docker.pkg.dev/<project>/<repository>/notes .
docker push <region>-docker.pkg.dev/<project>/<repository>/notes
gcloud run deploy notes --image <region>-docker.pkg.dev/<project>/<repository>/notes --region <region>
```

- Cloud Run gives `PORT`, and sends the requests through its own load balancer. One trusted hop is the load
  balancer, so `ClientIp.fromForwarded(trustedHops: 1)` gives the address of the client.
- Cloud Run can stop an instance that has no requests. Run the outbox relay and the jobs in a service with a
  minimum of one instance, or with CPU always allocated, not in the service that scales to zero.
- Give secrets, for example `DATABASE_URL`, from Secret Manager as variables of the environment.

## Postgres

Give the server `DATABASE_URL`, and make the stores from a `PgPool` of `cadence_sql`. Add
`HealthCheck.work(unitOfWork, root)`, so that readiness fails when the database is down. Tutorial
[step 8](../tutorial/step-08.md) has a service with Postgres and its container. The service does not change the
schema: apply its migration files with Flyway, or with an other migration tool, before the new version starts.

## Tests

`documentation/samples/test/runtimes_container_test.dart` compiles the server and checks its health. It is slow, so
it runs only with `CADENCE_CONTAINER`:

```sh
CADENCE_CONTAINER=host dart test test/runtimes_container_test.dart
CADENCE_CONTAINER=docker dart test test/runtimes_container_test.dart
```

With `docker`, the test compiles the server for Linux on x64, and runs it in an image from `debian:bookworm-slim`.

## Limits

- The test does not build the image from `dart:stable`. It builds an image from a program that it compiled for
  Linux, with the same `ENTRYPOINT`.
- One process uses one CPU core. Give each container one core, and run more containers for more load.

