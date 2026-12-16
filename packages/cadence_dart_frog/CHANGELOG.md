# Changelog

## 1.0.0

- fix: clear the default response headers of dart:io in serveFrog
## 0.8.0

- feature: wrap the id of a job in a value type

## 0.7.0

- feature: put the data last in the arguments of the servers, adapters, codecs and generators
- feature: name the optional arguments of the issue kinds
- feature: give the servers the same names
- fix: close a connection whose client does not read
- feature: run the stop and the workers of each server in one suite
- feature: run the timeouts of each server in one suite
- feature: share the stop and the count of open requests
- feature: send each request through one guarded path
- feature: share the small helpers of the servers

## 0.6.0

- fix: give each reason one form, and follow the STE check
- feature: share the startup code of the runtime adapters
- feature: wake the relay with LISTEN and NOTIFY

## 0.5.0

- fix: wait for the open requests when dart_frog stops
- fix: refuse a forwarded header that changes the routed path
- feature: give the test app the groups of App.build
- feature: write each issue in one form
- fix: need Dart 3.11 in each package and starter
- fix: limit the wait for an unread body, and close both sockets of the proxy

## 0.4.0

- fix: check the gateway trust of each authenticator, and keep the issuer seed private
- feature: give the settings of an app in groups
- feature: remove the call of a field
- fix: clear the small DCM rules
- feature: make issues from a list that can be empty

## 0.3.0

- fix: take the path of the catch-all route of dart_frog
- feature: refuse a request body that stalls with 408

## 0.2.1

- fix: give the response when the engine stops to read the body on dart_frog

## 0.2.0

- feature: refuse a gateway authenticator on a runtime with no gateway

## 0.1.0

- feature: run the jobs and the after-response work on dart_frog
- feature: add cadenceFrog for the file routes of dart_frog
- feature: add cadenceApp, the catch-all route of dart_frog
- feature: add cadenceProvider middleware
