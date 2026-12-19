# Changelog

## 1.0.0

- fix: wait for onClose of each socket when a server stops
- fix: close a socket with 1009 before a large message is in memory
- fix: refuse a short name of Windows for a hidden file in DirectorySource
- feature: serve sockets on shelf, the cadence server and relic

## 0.6.0

- feature: give a folder to its owner only with one function in cadence_io
- feature: start and serve the shelf and relic servers with one copy of the steps
- feature: replace chains through objects with getters
- feature: name the magic numbers of the other packages
- feature: wrap the id of a request in a value type

## 0.5.0

- feature: put the data last in the arguments of the servers, adapters, codecs and generators
- feature: name the optional arguments of the public functions of the core
- feature: name the optional arguments of the issue kinds
- feature: name the dependencies of the app deps in the test kit and the extensions
- feature: give the stores the same names
- feature: give the servers the same names
- feature: share the stop and the count of open requests
- feature: send each request through one guarded path
- feature: share the small helpers of the servers
- fix: bind the same local address in each server

## 0.4.0

- feature: refuse a path with dot segments
- feature: serve the compressed copy of a file
- feature: serve the files of a folder
- feature: name the parts of each runtime adapter the same
- feature: share the startup code of the runtime adapters
- feature: stop the start with every issue of the configuration

## 0.3.2

- fix: take no host from X-Forwarded-Host when a request has no Host
- fix: refuse a forwarded header that changes the routed path
- fix: need Dart 3.11 in each package and starter
- fix: limit the wait for an unread body, and close both sockets of the proxy

## 0.3.1

- fix: read only the forwarded header that the proxy writes
- fix: clear the small DCM rules

## 0.3.0

- feature: set the idle time of a kept-alive connection
- feature: close a connection whose client does not read the response
- feature: refuse a request body that stalls with 408

## 0.2.0

- feature: add cadence_server and serve an app from dart:io

## 0.1.0

- fix: ignore forwarded scheme and host headers unless a hop is trusted
- feature: add cadence_io with ClientIp, LogOutputs and FileTraceStore
