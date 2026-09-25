# Example: shop

An example service that uses cadence. It is a small product catalog, and it shows how a cadence app is laid out, served, tested and called.

Status: the service has two endpoints, `GetProduct` and `CreateProduct`, with in-memory stores and no authentication. A later change adds UpdateProduct and DeleteProduct next, and each of them adds its section to this walkthrough.

- [Setup](#setup)
- [Run it locally](#run-it-locally)
- [Walkthrough](#walkthrough)
- [How the code is laid out](#how-the-code-is-laid-out)
- [Tests](#tests)

## Setup

You need:

- The **Dart SDK 3.10.7 or later**. The packages say `sdk: ^3.10.7`. A Flutter SDK that includes Dart 3.10.7 or later also works. Check with `dart --version`.
- **curl**, to try the requests below. Any HTTP client works.
- Nothing else: no database, no Docker and no cloud account. The stores are in memory.

Get the dependencies. The repository is a [pub workspace](https://dart.dev/tools/pub/workspaces), so run `dart pub get` once, at the **root** of your clone. It resolves every package, this example included.

```sh
cd cadence   # the root of the repository
dart pub get
```

Do not run `dart pub get` in `examples/shop/shop_service` on its own: the packages use `resolution: workspace`, and only the root has the lock file.

## Run it locally

```sh
cd examples/shop/shop_service
dart run bin/server.dart
```

At startup the server prints its routes, the anonymous routes and how it finds the client IP. Then it listens:

```text
METHOD  PATH                   ENDPOINT       AUTH  SCOPES  IDEMPOTENCY
GET     /products/{productId}  GetProduct     none  -       -
POST    /products              CreateProduct  none  -       not applicable: the example has no idempotency store until a later change

Anonymous routes:
  GET /products/{productId} (none)
  POST /products (none)

Client IP: ClientIp.socket()
Listening on http://localhost:8080
```

- **Port.** Set `PORT` to use another port: `PORT=9000 dart run bin/server.dart`. On PowerShell, use `$env:PORT = '9000'` first.
- **Stop.** Press Ctrl+C. The server finishes the open requests, then stops.
- **Data.** Each start has fresh seed data (see [Seed data](#seed-data)). The products that you make are lost when the server stops.
- **Logs.** Each request writes one line of JSON to stdout: the request id, the endpoint, the status, the node of the decision diagram that decided the status, and the duration.

```json
{"time":"2026-12-07T12:39:36.091626Z","level":"info","message":"200 at to_content","requestId":"req_dbf458ecd6f367662cb917a5","endpoint":"GetProduct","routeTemplate":"/products/:productId","status":200,"terminalNode":"to_content","durationMs":0.889}
```

## Walkthrough

The examples use `localhost:8080`. The responses below are real, but the long list of security headers is left out. Each response has these headers:

| Header | Why |
|---|---|
| `x-request-id` | The id of the request. The same id is in the log line and in each problem |
| `vary: Accept` | The format of the body depends on `Accept` |
| `content-security-policy`, `x-frame-options`, `x-content-type-options`, `referrer-policy`, … | The secure defaults of `SecurityPolicy.strict()` |

### Get a product

```sh
curl -i localhost:8080/products/prd_1
```

```http
HTTP/1.1 200 OK
content-type: application/json
etag: "prd_1.1"
last-modified: Tue, 01 Dec 2026 00:00:00 GMT
vary: Accept
x-request-id: req_ca2bb871396824ca44c4c6e8

{"id":"prd_1","sku":"LAMP-01","name":"Desk lamp","description":"A small lamp for a desk.","price":{"amount":"19.95","currency":"EUR"},"images":null,"updatedAt":"2026-12-01T00:00:00.000Z"}
```

Things to notice:

- **Only the public fields.** The product also has a cost price, a supplier, a status and a version. `OutgoingProduct` in `shop_contracts` does not publish them.
- **Money is a string.** `"19.95"` keeps the exact amount. The store keeps minor units (`1995`).
- **`images` is `null`** because the request did not ask for it. Ask with `?include=images`:

```sh
curl -s 'localhost:8080/products/prd_1?include=images'
```

```json
{"id":"prd_1","sku":"LAMP-01","name":"Desk lamp","description":"A small lamp for a desk.","price":{"amount":"19.95","currency":"EUR"},"images":[],"updatedAt":"2026-12-01T00:00:00.000Z"}
```

`HEAD` gives the same headers and no body:

```sh
curl -I localhost:8080/products/prd_1
```

### Ask again only if it changed

The `ETag` is the id and the version of the product: `"prd_1.1"`. Send it back in `If-None-Match`. If the product did not change, the response is `304` with no body. The handler loads the product, but it does not build the response:

```sh
curl -i -H 'If-None-Match: "prd_1.1"' localhost:8080/products/prd_1
```

```http
HTTP/1.1 304 Not Modified
etag: "prd_1.1"
last-modified: Tue, 01 Dec 2026 00:00:00 GMT
vary: Accept
content-length: 0
```

`If-Modified-Since` works the same with the time of the last change:

```sh
curl -i -H 'If-Modified-Since: Tue, 01 Dec 2026 00:00:00 GMT' localhost:8080/products/prd_1
```

An older tag, for example `"prd_1.0"`, or an earlier date gives the full `200`. If a request has both headers, the engine uses only `If-None-Match`.

### Make a product

`POST /products` with a JSON body. `sku`, `name`, `price` and `supplierId` are required. `description` is optional. `status` is `draft` (the default) or `published`:

```sh
curl -i -X POST localhost:8080/products   -H 'Content-Type: application/json'   -d '{"sku":"DESK-01","name":"Standing desk","price":{"amount":"349.00","currency":"EUR"},"supplierId":"4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c","status":"published"}'
```

```http
HTTP/1.1 201 Created
content-type: application/json
location: /products/prd_3
etag: "prd_3.1"
vary: Accept
x-request-id: req_91a2b88d9e64102a6ce883e5

{"id":"prd_3","sku":"DESK-01","name":"Standing desk","description":null,"price":{"amount":"349.00","currency":"EUR"},"images":null,"updatedAt":"2026-12-07T12:44:30.005306Z"}
```

Things to notice:

- **The store makes the id**, the version (`1`) and the times. The first new product is `prd_3`, because the seed uses `prd_1` and `prd_2`.
- **`Location` and `ETag`** tell the client where the product is and which version it has. `GET /products/prd_3` gives the same `ETag`.
- **The incoming shape is not the outgoing shape.** The client sends `supplierId` and `status`, but a response never shows them. `IncomingCreateProduct` and `OutgoingProduct` are two contracts, so each can change on its own.
- **A draft is not public.** Without `"status":"published"`, the product is made, but `GET` gives `404`.

A SKU that an other product has gives `409`. The issue points to the field, and `ShopIssueMessages` gives it its message:

```sh
curl -i -X POST localhost:8080/products   -H 'Content-Type: application/json'   -d '{"sku":"LAMP-01","name":"Lamp","price":{"amount":"1.00","currency":"EUR"},"supplierId":"4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c"}'
```

```http
HTTP/1.1 409 Conflict
content-type: application/problem+json

{"type":"about:blank","title":"The request conflicts with the current state","status":409,"requestId":"req_425a4373e0bd247a15a8cd4f","issues":[{"code":"shop.sku_taken","source":"body","pointer":"/body/sku","message":"An other product has the SKU LAMP-01","params":{"sku":"LAMP-01"}}]}
```

A bad body gives **all** its problems in one `400`, also a field that the contract does not know:

```sh
curl -i -X POST localhost:8080/products   -H 'Content-Type: application/json'   -d '{"sku":"desk","price":{"amount":"349","currency":"EUR"},"supplierId":"nope","status":"discontinued","colour":"red"}'
```

| Pointer | Code | Message |
|---|---|---|
| `/body/sku` | `cadence.invalid_format` | Must be a sku |
| `/body/name` | `cadence.required` | Required |
| `/body/price/amount` | `cadence.invalid_format` | Must be an amount |
| `/body/supplierId` | `cadence.invalid_format` | Must be a UUID |
| `/body/status` | `cadence.not_one_of` | Must be one of: draft, published |
| `/body/colour` | `cadence.unknown_field` | Unknown field |

No body gives `400` with `cadence.required` at `/body`. A body that is not JSON, for example `Content-Type: text/plain`, gives `415`.

### Errors are problems

Every error is an [RFC 9457](https://www.rfc-editor.org/rfc/rfc9457) problem (`application/problem+json`) with a list of `issues`. Each issue has a stable `code`, a `message`, and `params` that a client can use to make its own message.

A product that is not there:

```sh
curl -i localhost:8080/products/prd_9
```

```http
HTTP/1.1 404 Not Found
content-type: application/problem+json

{"type":"about:blank","title":"The resource was not found","status":404,"requestId":"req_43e98156e1b3f5eaf83730e0","issues":[{"code":"cadence.not_found","source":"resource","message":"The product does not exist","params":{"resource":"product","id":"prd_9"}}]}
```

A draft gives the same `404`, so a client cannot see that the draft is there. A discontinued product gives `410 Gone`:

```sh
curl -i localhost:8080/products/prd_old
```

```http
HTTP/1.1 410 Gone
content-type: application/problem+json

{"type":"about:blank","title":"The resource is gone","status":410,"requestId":"req_2efc6cfca21d5505b4985c0c","issues":[{"code":"cadence.gone","source":"resource","message":"The product no longer exists","params":{"resource":"product","id":"prd_old"}}]}
```

A bad request reports **every** problem at once, each with a JSON pointer to the part of the request:

```sh
curl -i 'localhost:8080/products/lamp?include=images,bogus'
```

```http
HTTP/1.1 400 Bad Request
content-type: application/problem+json

{"type":"about:blank","title":"The request is invalid","status":400,"requestId":"req_e134e20212ea45a002b332f9","issues":[
  {"code":"cadence.invalid_format","source":"path","pointer":"/path/productId","message":"Must be a product id","params":{"format":"pattern","name":"product_id"},"received":"lamp"},
  {"code":"cadence.not_one_of","source":"query","pointer":"/query/include/1","message":"Must be one of: images, availability","params":{"allowed":["images","availability"]},"received":"bogus"}]}
```

(The body is one line. It is split here to make it easier to read.)

The engine answers some requests before any handler runs:

```sh
curl -i localhost:8080/orders/1                  # 404, "The route does not exist"
curl -i -X DELETE localhost:8080/products/prd_1  # 405, with allow: GET, HEAD, OPTIONS
curl -i -X OPTIONS localhost:8080/products/prd_1 # 204, with allow: GET, HEAD, OPTIONS
```

### Seed data

`localRoot` in [`shop_service/lib/local_root.dart`](shop_service/lib/local_root.dart) fills the store at each start:

| Id | Product | Status | `GET /products/:id` |
|---|---|---|---|
| `prd_1` | Desk lamp, `LAMP-01`, 19.95 EUR | published | `200` |
| `prd_2` | Oak chair, `CHAIR-01`, 129.00 EUR, no description | published | `200` |
| `prd_draft` | Sofa, `SOFA-01` | draft | `404` |
| `prd_old` | Stool, `STOOL-01` | discontinued | `410` |

Each seed product has version `1` and was last changed at `2026-12-01T00:00:00Z`. Thus its `ETag` is `"<id>.1"`.

## How the code is laid out

The service is split into two packages:

| Package | What is in it | Who uses it |
|---|---|---|
| [`shop_contracts`](shop_contracts) | The public contracts: the endpoints, the incoming and outgoing shapes, and the rules for ids and money | The server, and any Dart client |
| [`shop_service`](shop_service) | The internal model, the stores, the handlers, the app and the server | Only the server |

`shop_contracts` must not import `shop_service`, so the internal model can never leak into a client. The import check at the root (`dart run tool/check_imports.dart`) makes sure of this.

A request to `GET /products/prd_1` goes through these files:

1. [`bin/server.dart`](shop_service/bin/server.dart) calls `serveShelf` with `localRoot` and `buildShopApp`.
2. [`lib/build_shop_app.dart`](shop_service/lib/build_shop_app.dart) builds the `App` from the routes and the root. `App.build` does all startup checks and does no I/O.
3. [`lib/routes.dart`](shop_service/lib/routes.dart) lists the routes. Each route joins an endpoint to the factory of its handler.
4. [`shop_contracts/lib/products/get_product.dart`](shop_contracts/lib/products/get_product.dart) declares the endpoint: the method, the path, the incoming contract, the documented responses and issues.
5. [`lib/products/get_product_handler.dart`](shop_service/lib/products/get_product_handler.dart) is a `ResourceHandler`:
   - `load` finds the product and maps it to `found`, `missing` (`404`) or `gone` (`410`).
   - `etag` and `lastModified` give the validators. The engine uses them for `304` and `412`.
   - `handleFound` gives the `200`.
6. [`lib/products/product_responses.dart`](shop_service/lib/products/product_responses.dart) changes the internal `Product` into the public `OutgoingProduct`.
7. [`lib/products/product_store.dart`](shop_service/lib/products/product_store.dart) has the `ProductStore` interface and `MemoryProductStore`. The memory store keeps rows and parses them with the same row rules as a database store.

The other files:

| File | What it does |
|---|---|
| [`lib/shop_root.dart`](shop_service/lib/shop_root.dart) | `ShopRoot`: the objects that live as long as the process, for example the stores |
| [`lib/shop_deps.dart`](shop_service/lib/shop_deps.dart) | `ShopDeps`: what a handler gets for one request. `ShopDeps.fake` is for tests |
| [`lib/local_root.dart`](shop_service/lib/local_root.dart) | The root for a local machine, with the seed data |
| [`shop_contracts/lib/products/create_product.dart`](shop_contracts/lib/products/create_product.dart) | The endpoint `CreateProduct`, its incoming contract, and the domain kind `SkuTaken` |
| [`lib/products/create_product_handler.dart`](shop_service/lib/products/create_product_handler.dart) | An `ActionHandler`: it changes the request into a `NewProduct`, calls `ProductStore.create`, and gives the `201` |
| [`lib/shop_issue_messages.dart`](shop_service/lib/shop_issue_messages.dart) | `ShopIssueMessages`: the messages of the domain kinds of the shop |

## Tests

From the repository root, run the tests of both packages:

```sh
cd examples/shop/shop_contracts && dart test
cd ../shop_service && dart test
```

| Test | What it shows |
|---|---|
| `shop_contracts/test/get_product_test.dart` | The contracts on their own: round trips, rules and the endpoint |
| `shop_service/test/products_test.dart` | `Money`, and the row rules of `MemoryProductStore` |
| `shop_contracts/test/create_product_test.dart` | The CreateProduct contract: round trip, defaults, `SkuTaken` and the endpoint |
| `shop_service/test/create_product_test.dart` | CreateProduct through `MkApp`: `201`, `409`, every `400` issue, and what the handler gives the store |
| `shop_service/test/get_product_test.dart` | The endpoint through `MkApp`, with a scripted `MkProductStore`: `200`, `400`, `404`, `410`, `500` and `304` |
| `shop_service/test/get_product_handler_test.dart` | The endpoint with a `MemoryProductStore` and a `FakeUnitOfWork` |
| `shop_service/test/server_test.dart` | Starts `bin/server.dart` and sends real HTTP requests |
| `shop_service/test/contracts_test.dart` | Compares the public contracts with `test/contracts/v1.snapshot.json` |

`shopApp` in [`test/support/shop_app.dart`](shop_service/test/support/shop_app.dart) builds an `MkApp` with all routes and fakes. `MkApp` is strict: a test fails if the app gives a status or an issue that the endpoint does not document.

**Contract snapshots.** A change to a contract that is not breaking (for example, a new optional field or a new response) updates the snapshot when you run the tests. Commit the new snapshot with the change. A breaking change fails the test. If the break is on purpose, run the tests with `CADENCE_ACCEPT_BREAKING=1` and commit the new snapshot.

Before you commit, run all the checks of the repository from the root:

```sh
dart analyze
dart format --output=none --set-exit-if-changed .
dart run tool/check_imports.dart
```
