# Changelog

## 1.0.0

- feature: read back the issues that an endpoint declares with no catalog
- fix: limit the Retry-After time in cadence_treble to one year
- fix: ignore a malformed Location header in cadence_treble
- fix: ignore a problem pointer that is not a text in cadence_treble
- fix: refuse a request with a query parameter that the server cannot read back
- fix: read the numbers and booleans of a response of a text-only codec, such as XmlCodec
- fix: show the data of a CodecBody with its secrets hidden
- feature: send multipart bodies from CadenceClient
- feature: pick the body codec from the consumes of the endpoint
- feature: run the open of a socket through the decision diagram
- feature: rename each public parse that gives null to tryParse

## 0.7.0

- feature: move the test helpers of treble to cadence_treble_test
- feature: wrap the id of a request in a value type
- feature: make the fields of the test kit read only

## 0.6.0

- feature: put the data last in the arguments of sql, sqlite, auth, webhooks, uploads and treble
- feature: put the data last in the arguments of the contract package
- feature: name the optional arguments of the issue kinds
- feature: name the dependencies of the app deps in the test kit and the extensions

## 0.5.0

- fix: give each reason one form, and follow the STE check
- feature: refuse a cross-site write
- feature: give the issue of an upstream answer

## 0.4.1

- fix: stop the doubling of the treble backoff at its maximum
- fix: need Dart 3.11 in each package and starter
- fix: refuse a dot segment in a path value of the treble bridge

## 0.4.0

- feature: remove the call of a field
- fix: clear the small DCM rules
- feature: make issues from a list that can be empty
- fix: show no null in the texts of the other packages
- feature: document the excluded fields

## 0.3.0

- feature: wait for an operation in the Dart client
- feature: document the fields parameter
- feature: declare the fields that a client can select
- feature: refuse a request body that stalls with 408

## 0.2.0

- feature: read the problem codes with the namespace of the API

## 0.1.1

- fix: ignore the unknown fields of a response in the client

## 0.1.0

- feature: generate client response types
- feature: add the testing library with app.wire
- feature: add ctx.timeouts
- feature: add IssueCatalog and generated idempotency keys
- feature: add a typed Endpoint client
- feature: add checked() for treble results
- feature: convert between cadence and treble types
