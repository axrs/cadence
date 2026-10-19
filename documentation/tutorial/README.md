# Tutorial

Build one service step by step. The code of each step is in `examples/tutorial`.

For: A new user, in the first day. This section describes cadence 0.1, a pre-release. Back to the [documentation home](../README.md).

## Pages

| Step | What it adds |
|---|---|
| [Step 1: A first endpoint and its test](step-01.md) | `GET /products/:productId`: the contract, the store, the handler, the app and the tests |
| [Step 2: Validation and problem responses](step-02.md) | `GET /products?q=`: rules for each query parameter, a check of two parameters, and the problem response with every issue |
| [Step 3: Create a resource](step-03.md) | `POST /products`: a JSON body, `201` with `Location`, and a domain issue with 409 |
| [Step 4: Postgres and one transaction](step-04.md) | A store on Postgres, a unit of work with one transaction for each request, and tests on a real database |
| [Step 5: Update and delete with ETags](step-05.md) | `PUT` and `DELETE` with `If-Match`, resource handlers, 304, 412 and 428 |
| [Step 6: Authentication and permissions](step-06.md) | An authenticator, a scope for each write, a permission in the handler, 401 and 403 |
| [Step 7: Idempotency keys and effects](step-07.md) | `Idempotency-Key` for `POST`, a key store in the transaction, and an effect after the commit |
| [Step 8: Pagination and a container](step-08.md) | Cursor pages with a keyset, a signed cursor, and a native program in a container |
