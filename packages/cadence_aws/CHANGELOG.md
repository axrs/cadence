# Changelog

## 1.0.0

- fix: keep the time of the authentication in the connection of a socket
- fix: keep a new socket connection when a send of onOpen gets 410
- fix: encode published events with the JSON codec
- feature: keep connections in DynamoDB and send with PostToConnection

## 0.5.0

- fix: keep the leases of the AWS Emulator in the home folder
- feature: start the AWS Emulator for the tests in a shared container
- feature: move the JSON of Upload to an UploadJson codec
- feature: split the large files of webhooks, auth, uploads, aws and lambda
- feature: give each class of core a modifier
- feature: name the magic numbers of the other packages
- feature: wrap the id of a work in a value type
- feature: wrap the id of an upload in a value type
- feature: wrap the hash of a session in a value type
- feature: wrap the id of a request in a value type
- feature: wrap the id of an effect in a value type
- feature: wrap the ids of webhooks and SQS messages in value types

## 0.4.0

- feature: put the data last in the arguments of aws and lambda
- feature: name the optional arguments of the issue kinds
- feature: name the dependencies of the app deps in core
- feature: give the stores the same names
- feature: share the suite of the upload stores
- feature: share the keyset page of the SQL stores
- feature: name the conflict reasons of the stores once
- feature: share the stored Data and the replay of a response
- feature: share the comparison in constant time and the upload id
- feature: move the test helpers out of the runtime of the extensions
- fix: give the same answer for bad data and bad cursors in each store

## 0.3.0

- fix: give each reason one form, and follow the STE check
- feature: name the values of a URI and the job results the same way
- feature: share the codec of a stored issue
- feature: keep sessions in Postgres, SQLite and DynamoDB
- feature: publish events to EventBridge, SNS and SQS
- feature: keep the webhooks in DynamoDB
- feature: read the configuration from SSM Parameter Store
- feature: read the configuration from AWS Secrets Manager

## 0.2.1

- fix: wait one second for each receive of cadence job retry and discard
- fix: fence a lost claim in the DynamoDB idempotency store
- fix: refuse an S3 key with a dot segment
- fix: accept one media type only, and store the checked type in S3
- fix: need Dart 3.11 in each package and starter
- fix: change a job or an outbox entry only with the attempt of its claim
- fix: check the bytes of a held upload, and save the state of an upload only if it did not change

## 0.2.0

- fix: close the upload of S3 to the uploader after it completes
- feature: make issues from a list that can be empty
- fix: show no null in the texts of the other packages

## 0.1.0

- feature: add cadence outbox for deployed environments
- feature: add SqsClient
- feature: run the AWS store tests on the AWS Emulator
- feature: add S3 trace store
- feature: add the CloudWatch EMF metric export
- feature: add S3UploadStore
- feature: add DynamoPage
- feature: add DynamoDB rate-limit store
- feature: add DynamoDB outbox store
- feature: add DynamoDB idempotency store
- feature: add BatchedUnitOfWork
- feature: add the SigV4 signer and the AWS credentials
