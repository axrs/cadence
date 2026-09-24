# Example: shop

An example service that uses cadence. It shows the layout of a cadence app:

- `shop_contracts`: the public contracts. Server code and client code can use this package.
- `shop_service`: the internal models, the stores, the handlers and the transformers. Only the server uses this package.

`shop_contracts` must not import `shop_service`. The import check (`dart run tool/check_imports.dart`) makes sure of this.

Status: **0.1.0**. The service has one endpoint, `GetProduct`, with in-memory stores and no authentication.

## Run it locally

From the repository root:

```sh
dart pub get
cd examples/shop/shop_service
dart run bin/server.dart
```

The server prints its route listing and listens on `http://localhost:8080`. Set `PORT` to use another port. Press Ctrl+C to stop it; the server finishes the open requests first.

## Try it

A published product:

```sh
curl -i localhost:8080/products/prd_1
```

```http
HTTP/1.1 200 OK
content-type: application/json
x-request-id: req_…

{"id":"prd_1","sku":"LAMP-01","name":"Desk lamp","description":"A small lamp for a desk.","price":{"amount":"19.95","currency":"EUR"},"images":null,"updatedAt":"2026-12-01T00:00:00.000Z"}
```

A bad id and an unknown `include`, reported together in one problem:

```sh
curl -i 'localhost:8080/products/lamp?include=images,bogus'
```

```http
HTTP/1.1 400 Bad Request
content-type: application/problem+json

{"type":"about:blank","title":"The request is invalid","status":400,"requestId":"req_…","issues":[…]}
```

The seed data (`localRoot` in `shop_service/lib/local_root.dart`) has more cases:

| Path | Response |
|---|---|
| `/products/prd_1`, `/products/prd_2` | `200` |
| `/products/prd_1?include=images` | `200`, with `"images": []` (the seed rows keep no images) |
| `/products/prd_9` | `404`: no such product |
| `/products/prd_draft` | `404`: a draft is not public |
| `/products/prd_old` | `410`: the product is discontinued |
| `/orders/1` | `404`: no route |
| `DELETE /products/prd_1` | `405`, with `Allow: GET, HEAD, OPTIONS` |

## Tests

```sh
cd examples/shop/shop_service
dart test
```

The tests use `shopApp` in `test/support/shop_app.dart`, which builds an `MkApp` with all routes and fakes. `test/server_test.dart` starts `bin/server.dart` and sends real HTTP requests.

`test/contracts_test.dart` compares the public contracts with `test/contracts/v1.snapshot.json`. A change that is not breaking updates the snapshot, so commit it with the change. A breaking change fails the test. If the break is on purpose, run the tests with `CADENCE_ACCEPT_BREAKING=1` and commit the new snapshot.
