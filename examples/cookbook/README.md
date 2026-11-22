# Example: the cookbook

The code of the [cookbook](../../documentation/cookbook/README.md). Each folder is a package that passes
`cadence check` and `dart test`, and has the code of one recipe.

| Folder | Recipe |
|---|---|
| `list_with_cursors` | [A list with filters and cursors](../../documentation/cookbook/list-with-cursors.md) |
| `upload_with_ticket` | [A file upload with a ticket](../../documentation/cookbook/upload-with-ticket.md) |
| `webhook_to_job` | [A webhook that starts a job](../../documentation/cookbook/webhook-to-job.md) |
| `saga` | [A saga across two effects](../../documentation/cookbook/saga.md) |
| `scheduled_export` | [A scheduled export to download](../../documentation/cookbook/scheduled-export.md) |
| `tenant_rate_limits` | [Rate limits for each tenant](../../documentation/cookbook/tenant-rate-limits.md) |
| `export_operation` | [An export as a long-running operation](../../documentation/cookbook/export-operation.md) |
| `bff` | [A backend for a front end](../../documentation/cookbook/backend-for-frontend.md) |

To run a recipe:

```sh
cd examples/cookbook/list_with_cursors
cadence check
dart test
cadence dev
```
