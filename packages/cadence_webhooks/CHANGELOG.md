# Changelog

## 1.0.0

- fix: connect a webhook only to the public address that was checked
- fix: encode the data of outgoing webhooks with the JSON codec
## 0.8.0

- feature: move the routes of OutgoingWebhooks to a webhookRoutes function
- feature: split the large files of webhooks, auth, uploads, aws and lambda
- feature: name the magic numbers of the other packages
- feature: wrap the id of a request in a value type
- feature: wrap the ids of webhooks and SQS messages in value types
- feature: model the states of the other packages with sealed types
- feature: wrap the id of a job in a value type

## 0.7.0

- feature: put the data last in the arguments of sql, sqlite, auth, webhooks, uploads and treble
- feature: name the optional arguments of the issue kinds
- feature: name the dependencies of the app deps in the test kit and the extensions
- feature: give the stores the same names
- fix: index the stores in memory and the dispatch of Lambda
- feature: warn about a text pattern with no maximum length
- feature: share the comparison in constant time and the upload id
- feature: move the test helpers out of the runtime of the extensions

## 0.6.0

- fix: give each reason one form, and follow the STE check
- feature: declare the webhook events
- feature: send a webhook as an effect
- feature: keep the subscriptions and the deliveries of webhooks
- feature: sign and verify Standard Webhooks

## 0.5.0

- fix: keep a webhook payload in the replay window to the tolerance end
- fix: sign the replayed delivery again in expectWebhookConvention
- fix: ignore a webhook secret or a debug key of fewer than 16 bytes
- feature: give the test app the groups of App.build
- fix: need Dart 3.11 in each package and starter

## 0.4.0

- fix: refuse a timestamp out of range, and limit the depth of a JSON part
- feature: remove the call of a field
- fix: clear the small DCM rules

## 0.3.0

- feature: refuse a copy of a webhook delivery in an optional replay window

## 0.2.0

- feature: give 422 to validation issues

## 0.1.0

- feature: add MkWebhook and expectWebhookConvention
- feature: deduplicate on provider event ids
- feature: add the first provider preset
- feature: add WebhookAuthenticator with freshness checks
