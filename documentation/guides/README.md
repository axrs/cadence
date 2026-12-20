# Guides

One feature for each page: when to use it, the setup, the options, the issues and statuses, the tests and the limits.

For: A user with a task. Back to the [documentation home](../README.md).

## Pages

### Set up the app

| Page | The task |
|---|---|
| [Dependencies, roots and configuration](dependencies.md) | Give the handlers their stores, read the configuration, and make a root for each runtime |
| [Configuration and secrets](configuration.md) | Read the configuration at the start with a contract, from the environment, AWS Secrets Manager or SSM Parameter Store |
| [Feature flags](feature-flags.md) | Turn an endpoint or a branch of a handler on and off, with flags from a source that the app gives |

### Callers and security

| Page | The task |
|---|---|
| [Authentication and identities](authentication.md) | Verify a token, a key or a session cookie, check the scopes, and give the handler the user |
| [Permissions, also for each field](permissions.md) | Check the rules of the app in the gates, refuse one field, hide a resource or a field |
| [Security defaults, CORS and limits](security.md) | Know the safe defaults, allow a browser app, and change a limit |
| [Cookies](cookies.md) | Set a cookie with safe defaults, and remove it again |

### Requests and responses

| Page | The task |
|---|---|
| [Generated contracts](generated-contracts.md) | Annotate a class, and let `build_runner` write its contract, its `toData` and its members |
| [Preconditions, ETags and caching](preconditions.md) | Give validators and cache rules, answer 304, and refuse a lost update with 412 |
| [Idempotency keys](idempotency.md) | Let a client send a `POST` again, and do the operation one time |
| [CBOR, XML, forms and compression](codecs.md) | Accept and send more formats than JSON, and compress large responses |
| [Pagination, filters and sorts](pagination.md) | Give a list one page at a time, with filters and sorts that a client chooses |
| [Sparse fieldsets](sparse-fieldsets.md) | Let a client ask for only some fields of a response with `?fields=` |
| [The problem format](problem-details.md) | What an error response holds, why cadence uses RFC 9457, and how a client reads it |
| [The messages of the problems](messages.md) | Change the text of the messages, and add languages, with the translation files of Slang |

### Limits and load

| Page | The task |
|---|---|
| [Rate limits and quotas](rate-limits.md) | Limit the requests of an address, an account, a caller or a tenant |
| [Overload protection](overload.md) | Keep a slow endpoint from taking the capacity of the others, and shed load when the process is full |

### Files, streams and sockets

| Page | The task |
|---|---|
| [Uploads and upload tickets](uploads.md) | Take a large file with a ticket, and claim it in a request of the app |
| [Streamed responses and exports](streaming.md) | Send a large read as NDJSON, a CBOR sequence or CSV, and a download with ranges |
| [Static files](static-files.md) | Serve the files of a front end, with validators, `304`, ranges and a cache rule |
| [WebSockets](websockets.md) | Keep a socket open, and send messages with contracts in both directions, after the commit |

### Background work and events

| Page | The task |
|---|---|
| [Background jobs and schedules](jobs.md) | Do slow work after the response, with retries, and run work at fixed times |
| [Long-running operations](long-running-operations.md) | Answer `202`, run the work in a job, and let the client read its status |
| [Domain events on a broker](domain-events.md) | Publish the events of the app to EventBridge, SNS, SQS or a broker of your own, after the commit |

### Other systems

| Page | The task |
|---|---|
| [Incoming webhooks](webhooks.md) | Verify, deduplicate and record the events of a provider, and process them in a job |
| [Outgoing webhooks](outgoing-webhooks.md) | Send the events of the app to the endpoints of the customers, signed, with retries |
| [Outbound calls, circuit breakers and bulkheads](outbound-calls.md) | Call another service with the client of the app, in the trace, with a breaker and a bulkhead |

For a browser app with its own backend, see the recipe
[A backend for a front end](../cookbook/backend-for-frontend.md): it joins sessions, outbound calls and static files.

The guides to [testing](../testing/README.md), [operations](../operations/README.md) and
[clients](../clients/README.md) are in their own sections.
