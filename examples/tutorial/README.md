# Example: the tutorial

The code of the [tutorial](../../documentation/tutorial/README.md): one shop service, built in steps. Each folder
`step_NN` is a package that passes `cadence check` and `dart test`, and the page of the step explains its change
from the folder before.

| Folder | Step |
|---|---|
| `step_01` | [A first endpoint and its test](../../documentation/tutorial/step-01.md) |
| `step_02` | [Validation and problem responses](../../documentation/tutorial/step-02.md) |
| `step_03` | [Create a resource](../../documentation/tutorial/step-03.md) |
| `step_04` | [Postgres and one transaction](../../documentation/tutorial/step-04.md) |
| `step_05` | [Update and delete with ETags](../../documentation/tutorial/step-05.md) |
| `step_06` | [Authentication and permissions](../../documentation/tutorial/step-06.md) |
| `step_07` | [Idempotency keys and effects](../../documentation/tutorial/step-07.md) |
| `step_08` | [Pagination and a container](../../documentation/tutorial/step-08.md) |

To run a step:

```sh
cd examples/tutorial/step_01
cadence check
dart test
cadence dev
```
