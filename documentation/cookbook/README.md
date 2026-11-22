# Cookbook

Complete recipes. Each recipe is tested in `examples/cookbook`.

For: A user with a known problem. This section describes cadence 0.1, a pre-release. Back to the [documentation home](../README.md).

## Pages

| Page | The problem |
|---|---|
| [A list with filters and cursors](list-with-cursors.md) | Give a long list one page at a time, with filters, sorts and signed cursors |
| [A file upload with a ticket](upload-with-ticket.md) | Take a file with a ticket, and claim it one time in a request of the app |
| [A webhook that starts a job](webhook-to-job.md) | Verify the events of a provider, answer at once, and do the work one time in a job |
| [A saga across two effects](saga.md) | Call two other systems in steps, retry each step, and undo the first step if the second fails for good |
| [A scheduled export to download](scheduled-export.md) | Make an export each night with a scheduled job, and stream its rows as CSV or NDJSON |
| [Rate limits for each tenant](tenant-rate-limits.md) | Give each tenant a rate and a monthly quota from its plan, and keep one user from using all of it |
| [An export as a long-running operation](export-operation.md) | Answer `202`, run a slow export in a job, and let the client read its status on a server and on Lambda |
| [A backend for a front end](backend-for-frontend.md) | Serve a browser app and its API from one app, keep the upstream token in a session, and refuse writes from another site |
