# Changelog

## 1.0.0

- fix: add a limit for the open sockets of a server
- fix: limit the time of each message of a socket to the request timeout
- fix: give the context of a Lambda authorizer to GatewayClaimsAuthenticator
- fix: give each cookie its own header behind a load balancer with single-value headers
- fix: encode the input of SQS jobs with the JSON codec; SqsJobMessage.encode gives Checked<String>
- feature: warn about socket limits that API Gateway does not allow
- feature: read the WebSocket events of API Gateway

## 0.7.0

- feature: split the large files of webhooks, auth, uploads, aws and lambda
- feature: replace chains through objects with getters
- feature: name the magic numbers of the other packages
- feature: wrap the id of a request in a value type
- feature: model the states of the other packages with sealed types
- feature: wrap the id of a job in a value type

## 0.6.0

- feature: put the data last in the arguments of aws and lambda
- feature: name the optional arguments of the public functions of the core
- feature: name the optional arguments of the issue kinds
- feature: name the dependencies of the app deps in the test kit and the extensions
- fix: index the stores in memory and the dispatch of Lambda
- feature: give each adapter the same headers of a response

## 0.5.0

- fix: give each reason one form, and follow the STE check
- feature: export only the public API of the CLI and Lambda packages
- feature: name the test doubles with one rule
- feature: put the dependencies last in each public API

## 0.4.0

- fix: serve each version of a route key in the Lambda dispatch
- fix: continue the Lambda loop when a streamed body fails
- fix: take the port of an ALB host, and do not throw on a bad host
- feature: give the test app the groups of App.build
- feature: write each issue in one form
- fix: refuse base64 with bits after the end, and a time out of range, in the authenticators

## 0.3.0

- feature: remove the call of a field
- fix: clear the small DCM rules
- fix: show no null in the texts of the other packages

## 0.2.0

- feature: give the issue codes of the framework a namespace

## 0.1.0

- feature: warn about body limits above the Lambda payload
- feature: list the streaming routes that a buffered integration buffers
- feature: answer 413 for streams on buffered integrations
- feature: stream responses on streaming integrations
- feature: add serveScheduled as a relay shortcut
- feature: handle EventBridge Scheduler events
- feature: add serveJobs for SQS batches
- feature: refuse a gateway authenticator on a runtime with no gateway
- feature: take client IP and HTTPS from requestContext
- feature: add GatewayClaimsAuthenticator
- feature: add MkEvents and Lambda conformance adapters
- feature: add Dispatch strategies
- feature: add the ALB format
- feature: add the API Gateway v1 format
- feature: add EventFormat and the API Gateway v2 format
- feature: propagate deadlines and X-Ray trace ids
- feature: add the invocation loop and init error reporting
- feature: add LambdaRuntimeClient and Invocation
