# Changelog

## 1.0.0

- fix: wait for onClose of each socket when a server stops
- fix: clear the default response headers of dart:io in serveShelf
- feature: serve sockets on shelf, the cadence server and relic

## 0.14.0

- feature: start and serve the shelf and relic servers with one copy of the steps
- feature: name the magic numbers of the other packages

## 0.13.0

- feature: put the data last in the arguments of the servers, adapters, codecs and generators
- feature: name the optional arguments of the issue kinds
- feature: give the servers the same names
- feature: run the stop and the workers of each server in one suite
- feature: run the timeouts of each server in one suite
- feature: share the stop and the count of open requests
- feature: send each request through one guarded path
- feature: give each adapter the same headers of a response
- feature: share the small helpers of the servers
- fix: bind the same local address in each server

## 0.12.0

- fix: give each reason one form, and follow the STE check
- feature: name the values of a URI and the job results the same way
- feature: name the parts of each runtime adapter the same
- feature: share the startup code of the runtime adapters
- feature: wake the relay with LISTEN and NOTIFY

## 0.11.0

- fix: refuse an admin path after a path version on the main port
- fix: refuse a forwarded header that changes the routed path
- fix: give the reason phrase, and fix the small papercuts
- feature: give the test app the groups of App.build
- feature: write each issue in one form
- fix: need Dart 3.11 in each package and starter
- fix: limit the wait for an unread body, and close both sockets of the proxy
- fix: refuse a response header with CR, LF or NUL

## 0.10.0

- fix: check the gateway trust of each authenticator, and keep the issuer seed private
- fix: read only the forwarded header that the proxy writes
- feature: give the settings of an app in groups
- feature: give the port of a server
- feature: remove the call of a field
- fix: clear the small DCM rules

## 0.9.0

- feature: set the idle time of a kept-alive connection
- feature: close a connection whose client does not read the response
- feature: refuse a request body that stalls with 408
- fix: log an error outside the engine, and give 400 for a target that shelf refuses

## 0.8.0

- feature: add cadence_server and serve an app from dart:io

## 0.7.1

- fix: give the response when the engine stops to read the body on dart_frog
- fix: give the response when the handler stops to read the body

## 0.7.0

- feature: refuse a gateway authenticator on a runtime with no gateway

## 0.6.0

- fix: ignore forwarded scheme and host headers unless a hop is trusted
- feature: add cadence_io with ClientIp, LogOutputs and FileTraceStore
- feature: move AfterResponseQueue, JobWorkers and RelayWorker into cadence

## 0.5.0

- feature: add TraceStore with in-memory and file stores
- feature: serve the admin routes on their own port in the shop
- feature: add the stdout, stderr and file log outputs

## 0.4.0

- feature: stream responses with chunked encoding
- feature: run the outbox relay in process

## 0.3.0

- feature: add MkJobs and job matchers
- feature: run job workers and the scheduler in process

## 0.2.0

- feature: detect HTTPS from the forwarded protocol
- feature: add idempotency startup checks

## 0.1.0

- feature: add ClientIp.fromForwarded with trusted hops
- feature: serve the shop locally from bin/server.dart
- feature: drain requests and after-response work on shutdown
- feature: add serveShelf with startup listing and exit code 78
- feature: pass conformance with handleHttpRequest over dart:io
- feature: run after-response work once the response is returned
- feature: convert RawResponse to shelf responses
- feature: convert shelf requests to RawRequest
