# Changelog

## 1.0.0

- fix: let a client send the bytes again after a write of an upload failed
- fix: release a claimed upload when the work of the request rolls back
## 0.7.0

- feature: give a folder to its owner only with one function in cadence_io
- feature: move the JSON of Upload to an UploadJson codec
- feature: split the large files of webhooks, auth, uploads, aws and lambda
- feature: wrap the id of an upload in a value type

## 0.6.0

- feature: put the data last in the arguments of sql, sqlite, auth, webhooks, uploads and treble
- feature: name the optional arguments of the issue kinds
- feature: name the dependencies of the app deps in the test kit and the extensions
- feature: warn about a text pattern with no maximum length
- feature: share the suite of the upload stores
- feature: share the comparison in constant time and the upload id

## 0.5.0

- fix: give each reason one form, and follow the STE check
- feature: name the values of a URI and the job results the same way
- feature: name the test doubles with one rule
- feature: put the dependencies last in each public API

## 0.4.1

- fix: compare the media types of the ticket and the PUT in one form
- fix: give the status of the store when an upload route fails
- fix: accept one media type only, and store the checked type in S3
- fix: need Dart 3.11 in each package and starter
- fix: check the bytes of a held upload, and save the state of an upload only if it did not change

## 0.4.0

- fix: keep the errors of the local upload store internal, and name SVG
- feature: remove the call of a field
- feature: make issues from a list that can be empty

## 0.3.0

- feature: check the samples of each contract
- feature: remove the containers of cadence dev and the schema lists of the stores
- fix: give 400 for a query whose escapes do not decode

## 0.2.0

- feature: give the issue codes of the framework a namespace

## 0.1.0

- feature: add S3UploadStore
- feature: add MkUploadStore
- feature: add a local disk UploadStore
- feature: add Uploads, purposes and the ticket flow
