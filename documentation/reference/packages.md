# The packages

Each package of cadence, the cadence packages that it depends on, and the imports that it must not use. `tool/gen_reference.dart` writes this page from each `pubspec.yaml` and from the rules of `tool/check_imports.dart`. Do not change it. This page describes cadence 0.1, a pre-release.

The rules keep the core free of a runtime: `cadence_contract` runs in a browser or in Flutter, and `cadence` runs on each runtime. See [the architecture](../concepts/architecture.md#the-packages).

| Package | What it has | Depends on | Must not import |
|---|---|---|---|
| `cadence` | The cadence core. The decision engine, routes, codecs, units of work and effects. | `cadence_contract` | `dart:io`, `package:shelf`, `package:dart_frog`, `package:aws`, `package:treble/`, `package:slang/` |
| `cadence_auth` | Authentication presets for cadence. JWT verification, OIDC, API keys and HTTP Basic. | `cadence`, `cadence_contract` | `package:treble/`, `package:slang/` |
| `cadence_aws` | AWS stores for cadence. DynamoDB, S3 and CloudWatch, signed with SigV4 and no AWS SDK. | `cadence`, `cadence_contract`, `cadence_uploads`, `cadence_webhooks` | `package:treble/`, `package:slang/` |
| `cadence_cbor` | The CBOR codec for cadence. Timestamps, byte strings, big numbers and decimals. | `cadence`, `cadence_contract` | `package:treble/`, `package:slang/` |
| `cadence_cli` | The cadence command line. Check, list and serve a cadence app from its cadence.yaml. | `cadence`, `cadence_auth`, `cadence_aws`, `cadence_contract`, `cadence_io`, `cadence_lambda`, `cadence_lints`, `cadence_shelf`, `cadence_webhooks` | `package:treble/`, `package:slang/` |
| `cadence_contract` | Shared contracts for cadence. Data, schemas, issues, contracts and endpoints. | None | `dart:io`, `dart:html`, `package:shelf`, `package:dart_frog`, `package:flutter/`, `package:cadence`, `package:treble/`, `package:slang/` |
| `cadence_contract_gen` | The code generator for cadence contracts. Writes the contracts of annotated classes with build_runner. | None | `package:treble/`, `package:slang/` |
| `cadence_dart_frog` | The dart_frog adapter for cadence. Serve a cadence app from a dart_frog project. | `cadence`, `cadence_contract`, `cadence_io`, `cadence_shelf` | `package:treble/`, `package:slang/` |
| `cadence_io` | The parts of a cadence server that use dart:io and no web framework. Each server adapter uses them. | `cadence`, `cadence_contract` | `package:shelf`, `package:dart_frog`, `package:treble/`, `package:slang/` |
| `cadence_lambda` | The AWS Lambda runtime of cadence. A client of the Runtime API and the invocation loop. | `cadence`, `cadence_contract` | `package:shelf`, `package:treble/`, `package:slang/` |
| `cadence_lambda_test` | Test tools for the AWS Lambda runtime of cadence. A Runtime API in memory and over HTTP, events and conformance adapters. | `cadence`, `cadence_contract`, `cadence_lambda`, `cadence_test` | `package:treble/`, `package:slang/` |
| `cadence_lints` | The lint rules of cadence, as a plugin of the Dart analysis server. Finds code that throws in a handler. | None | `package:treble/`, `package:slang/` |
| `cadence_otel` | The OpenTelemetry export for cadence. Sends the spans of an app to a collector over OTLP/HTTP. | `cadence`, `cadence_contract` | `package:treble/`, `package:slang/` |
| `cadence_relic` | The relic adapter for cadence. Serve a cadence app with the relic web server. | `cadence`, `cadence_contract`, `cadence_io` | `package:shelf`, `package:dart_frog`, `package:treble/`, `package:slang/` |
| `cadence_server` | The cadence HTTP server. Serve a cadence app straight from dart:io, with no web framework. | `cadence`, `cadence_contract`, `cadence_io` | `package:shelf`, `package:dart_frog`, `package:treble/`, `package:slang/` |
| `cadence_shelf` | The shelf adapter for cadence. Serve a cadence app from a local server or a container. | `cadence`, `cadence_contract`, `cadence_io` | `package:treble/`, `package:slang/` |
| `cadence_slang` | The messages of the problems of cadence from the translations of Slang, in each language of the app. | `cadence`, `cadence_contract` | `package:treble/` |
| `cadence_sql` | SQL units of work for cadence. One Postgres transaction for each request. | `cadence`, `cadence_contract`, `cadence_webhooks` | `package:treble/`, `package:slang/` |
| `cadence_sqlite` | SQLite units of work and stores for cadence. One transaction for each request, with one write queue. | `cadence`, `cadence_contract` | `package:shelf`, `package:dart_frog`, `package:postgres`, `package:cadence_sql/`, `package:treble/`, `package:slang/` |
| `cadence_test` | Test tools for cadence. Mocks, fakes, matchers and conformance suites. | `cadence`, `cadence_auth`, `cadence_contract`, `cadence_io`, `cadence_uploads`, `cadence_webhooks` | `package:treble/`, `package:slang/` |
| `cadence_test_gen` | The optional code generator of cadence_test. Writes the call types, the Mk and the Fake of an interface. | None | `package:treble/`, `package:slang/` |
| `cadence_treble` | The optional bridge between cadence and the treble HTTP client. Converters, checked results and a typed client. | `cadence`, `cadence_contract` | `package:slang/` |
| `cadence_treble_test` | Test tools for the treble bridge of cadence. A treble wire over an MkApp, and answers of a cadence server for MkWire. | `cadence`, `cadence_contract`, `cadence_test`, `cadence_treble` | `package:slang/` |
| `cadence_uploads` | Upload tickets for cadence. Purposes, the ticket flow and the upload stores. | `cadence`, `cadence_contract`, `cadence_io` | `package:treble/`, `package:slang/` |
| `cadence_webhooks` | Incoming webhooks for cadence. Signed requests, freshness checks and provider presets. | `cadence`, `cadence_contract` | `package:treble/`, `package:slang/` |
| `cadence_xml` | The XML codec for cadence. The shape of RFC 9457 appendix B for each body. | `cadence`, `cadence_contract` | `package:treble/`, `package:slang/` |

An app that shares its contracts has two packages. Its `_contracts` package must not import its `_service` package, so that a client can use the contracts with no server code.
