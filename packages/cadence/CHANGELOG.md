# Changelog

## Unreleased

- feature: add UnitOfWork with root and request dependencies
- feature: adopt X-Request-Id and log one summary line per request
- feature: add interceptor chain with Exchange and withRoot
- feature: strip HEAD bodies and set X-Request-Id
- feature: add the safety net for thrown exceptions
- feature: check outgoing data against the response contract
- feature: negotiate Accept and run handle in the PROCESS phase
- feature: add RequestContext and the ensureAuthorized and ensurePaid gates
- feature: add sealed ApiHandler with ActionHandler
- feature: require declared precondition headers with 428
- feature: parse incoming requests in from_content
- feature: add 413 and 415 body checks
- feature: enforce Endpoint.authentication with 401 and 403
- feature: add Authenticator, Identity and NoAuthenticator
- feature: answer 501, 405, OPTIONS and TRACE in the SYSTEM phase
- feature: add SystemPolicy with 503, 414 and 431 checks
- feature: add RouteListing and App.describe
- feature: add App.build and an App.call that never throws
- feature: collect startup issues for App.build
- feature: add route keys, byName lookup and overlap detection
- feature: add Route.of and RouteTable with 404 and 405
- feature: add path templates with parameter matching
- feature: add ResponseSpec and the general Endpoint constructor
- feature: encode replies into RawResponse
- feature: add CodecRegistry with Accept negotiation
- feature: add canDecode and canEncode flags to codecs
- feature: add decode-only FormCodec
- feature: add Codec interface and JsonCodec
- feature: add Payload and Reply variants
- feature: add MapOf with key and value rules
- feature: redact values once before any log sink
- feature: add request summary line and JSON logs
- feature: add DecisionTrace and the Node enum
- feature: add RawResponse and EncodedBody
- feature: add RawRequest with RequestBody, RequestMeta and Principal
- feature: add Headers, HttpMethod and StatusClass
