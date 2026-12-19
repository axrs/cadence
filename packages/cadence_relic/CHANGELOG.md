# Changelog

## 1.0.0

- fix: wait for onClose of each socket when a server stops
- fix: close a socket with 1009 before a large message is in memory
- feature: serve sockets on shelf, the cadence server and relic

## 0.8.0

- feature: start and serve the shelf and relic servers with one copy of the steps
- feature: name the magic numbers of the other packages

## 0.7.0

- feature: name the optional arguments of the issue kinds
- feature: give the servers the same names
- feature: run the stop and the workers of each server in one suite
- feature: run the timeouts of each server in one suite
- feature: share the stop and the count of open requests
- feature: send each request through one guarded path
- feature: give each adapter the same headers of a response
- feature: share the small helpers of the servers
- fix: bind the same local address in each server

## 0.6.0

- fix: give each reason one form, and follow the STE check
- feature: name the values of a URI and the job results the same way
- feature: name the relic server CadenceRelicServer
- feature: name the parts of each runtime adapter the same
- feature: share the startup code of the runtime adapters
- feature: wake the relay with LISTEN and NOTIFY

## 0.5.0

- fix: write the relic client address in the form of dart:io
- fix: give a Fail when the host of startRelic does not resolve
- fix: keep a charset that dart:convert does not know on a relic response
- fix: refuse an admin path after a path version on the main port
- fix: refuse a forwarded header that changes the routed path
- feature: give the test app the groups of App.build
- feature: write each issue in one form
- fix: need Dart 3.11 in each package and starter
- fix: limit the wait for an unread body, and close both sockets of the proxy

## 0.4.0

- fix: check the gateway trust of each authenticator, and keep the issuer seed private
- feature: give the settings of an app in groups
- feature: give the port of a server
- feature: use the type of a simple app in the starters
- feature: remove the call of a field
- fix: clear the small DCM rules

## 0.3.0

- feature: set the idle time of a kept-alive connection
- feature: close a connection whose client does not read the response
- feature: refuse a request body that stalls with 408

## 0.2.1

- fix: give the response when the engine stops to read the body on relic

## 0.2.0

- feature: refuse a gateway authenticator on a runtime with no gateway

## 0.1.0

- feature: run the jobs, the outbox relay and the admin port on relic
- feature: detect the client IP and HTTPS on relic
- feature: add serveRelic with the startup listing and a graceful stop
- feature: mount a cadence app under a path in a RelicApp
- fix: keep the content type of a relic response as the app gave it
- feature: add the relic adapter and cadenceHandler
