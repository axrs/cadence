# Example

A first session with a new service:

```sh
cadence create notes
cd notes
cadence check                 # App.build, the lints and the contract snapshots
cadence routes                # the routes, as a table
cadence dev                   # serves the app on localhost:8080, and reloads it
cadence explain GET /notes/nte_1
```

Each command has `--help`. The [CLI reference](../../../documentation/reference/cli.md) describes each one.
