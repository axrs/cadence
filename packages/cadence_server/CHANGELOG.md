# Changelog

## 1.0.0

- fix: wait for onClose of each socket when a server stops
- feature: serve sockets on shelf, the cadence server and relic

## 0.7.0

- feature: name the magic numbers of the other packages

## 0.6.0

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

## 0.5.0

- fix: give each reason one form, and follow the STE check
- feature: name the values of a URI and the job results the same way
- feature: name the parts of each runtime adapter the same
- feature: share the startup code of the runtime adapters

## 0.4.0

- fix: take the first loopback URL of a worker only in the supervisor
- fix: keep the supervisor up when a worker writes bytes that are not UTF-8
- fix: refuse a response header that a server cannot send
- fix: refuse a forwarded header that changes the routed path
- fix: give the reason phrase, and fix the small papercuts
- feature: write each issue in one form
- fix: need Dart 3.11 in each package and starter
- fix: limit the wait for an unread body, and close both sockets of the proxy

## 0.3.0

- fix: check the gateway trust of each authenticator, and keep the issuer seed private
- feature: give the settings of an app in groups
- feature: give the port of a server
- fix: clear the small DCM rules

## 0.2.0

- feature: set the idle time of a kept-alive connection
- feature: close a connection whose client does not read the response
- feature: refuse a request body that stalls with 408

## 0.1.0

- fix: stop a worker when its supervisor ends
- feature: add the port-per-worker mode
- feature: share one port through the supervisor
- feature: forward signals and stop the workers in time
- feature: start and restart worker processes
- feature: stop gracefully and drain the after-response work
- feature: add cadence_server and serve an app from dart:io
