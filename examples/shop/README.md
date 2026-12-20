# Example: shop

An example service that uses cadence. It is a small product catalog, and it shows how a cadence app is laid out, served, tested and called.

The service has nine endpoints, with a database in memory. The reads need no caller. A change of a product and the export need catalog staff with a bearer token, and a refund needs support staff. Each request runs in a transaction, except the export:

| Endpoint | Request | Shows |
|---|---|---|
| `GetProduct` | `GET /products/:productId` | A `ResourceHandler`, `404` / `410`, `ETag` and `304` |
| `SearchProducts` | `GET /products?q=…` | The parsing of the query string, and rules that use two parameters |
| `ListProducts` | `GET /catalog` | Signed keyset cursors, declared sorts and filters, and the `Link` header; on Postgres with `PgKeyset` and `PgFilter` |
| `CreateProduct` | `POST /products` | A JSON body, `201` with `Location`, a domain issue (`409`), an optional `Idempotency-Key`, and the event `ProductCreated` through the outbox |
| `UpdateProduct` | `PUT /products/:productId` | A required `If-Match`: `428` and `412` |
| `PatchProduct` | `PATCH /products/:productId` | A JSON merge patch (RFC 7396): a field that the patch does not name keeps its value |
| `DeleteProduct` | `DELETE /products/:productId` | A required `If-Match`, and `204` |
| `ExportProducts` | `GET /exports/products` | A route with no transaction (`WorkScope.none`) that reads the committed rows |
| `CreateRefund` | `POST /shops/:shopId/orders/:orderId/refunds` | A body with variants (a sealed class), the rules of a domain, a required `Idempotency-Key`, and events |

- [Setup](#setup)
- [Run it locally](#run-it-locally)
- [Explore requests with cadence dev](#explore-requests-with-cadence-dev)
- [Walkthrough](#walkthrough)
- [How the code is laid out](#how-the-code-is-laid-out)
- [Tests](#tests)

## Setup

You need:

- The **Dart SDK 3.11 or later**. The packages say `sdk: ^3.11.0`. A Flutter SDK that includes Dart 3.11 or later also works. Check with `dart --version`.
- **curl**, to try the requests below. Any HTTP client works.
- Nothing else: no database server, no Docker and no cloud account. The database is in memory.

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
METHOD  PATH                                      ENDPOINT                AUTH      SCOPES          IDEMPOTENCY
GET     /products/{productId}                     GetProduct              none      -               -
POST    /products                                 CreateProduct           required  products:write  optional
PUT     /products/{productId}                     UpdateProduct           required  products:write  -
PATCH   /products/{productId}                     PatchProduct            required  products:write  not applicable: …
DELETE  /products/{productId}                     DeleteProduct           required  products:write  -
GET     /products                                 SearchProducts          none      -               -
GET     /catalog                                  ListProducts            none      -               -
GET     /exports/products                         ExportProducts          required  products:write  -
POST    /shops/{shopId}/orders/{orderId}/refunds  CreateRefund            required  refunds:write   required
GET     /openapi.json                             GetOpenApiDocument      none      -               -
…
GET     /_admin/ping                              AdminPing               none      -               -
GET     /_admin/health                            AdminHealth             none      -               -
…

Anonymous routes:
  GET /products/{productId} (none)
  GET /products (none)
  GET /catalog (none)
  …

Routes with no unit of work:
  GET /exports/products (work: none)

Client IP: ClientIp.socket()
Outbox relay: batch 50, idle 5000 ms
Admin routes on http://127.0.0.1:8081/_admin
Listening on http://127.0.0.1:8080
```

- **Port.** Set `PORT` to use another port: `PORT=9000 dart run bin/server.dart`. On PowerShell, use `$env:PORT = '9000'` first.
- **Admin routes.** `/_admin/health` and the other admin routes are on port 8081 only. Set `SHOP_ADMIN_PORT` to use another port.
- **The API document.** Open `http://localhost:8080/openapi` in a browser.
- **Commit delay.** Set `SHOP_COMMIT_DELAY_MS` to make each commit wait. See [Two requests at the same time](#two-requests-at-the-same-time).
- **Log format.** Set `SHOP_LOG_FORMAT` to `text` or `logfmt`. The default is `jsonl`.
- **Minimum client version.** Set `SHOP_MINIMUM_CLIENT_VERSION` to stop older clients. See [Stop old clients](#stop-old-clients).
- **A bad value.** [`lib/shop_config.dart`](shop_service/lib/shop_config.dart) reads each variable with a contract. A bad value, for example `PORT=80a`, does not start the server: it writes every issue, for example `/config/PORT`, and exits with 78.
- **Stop.** Press Ctrl+C. The server finishes the open requests, then stops.
- **Data.** Each start has fresh seed data (see [Seed data](#seed-data)). The products that you make are lost when the server stops.
- **Logs.** Each request writes one summary line of JSON to stdout: the request id, the method, the path, the endpoint, the status, the node of the decision diagram that decided the status, and the duration. A handler writes its own lines with `ctx.logger`, and each of them has the same request fields. `GetProduct` writes `product.read`, and `CreateProduct` writes `product.created`:

```json
{"time":"2026-12-08T10:15:00.123Z","level":"info","message":"product.read","requestId":"req_dbf458ecd6f367662cb917a5","method":"GET","path":"/products/prd_1","routeTemplate":"/products/:productId","endpoint":"GetProduct","version":"1","productId":"prd_1"}
{"time":"2026-12-08T10:15:00.124Z","level":"info","message":"200 at to_content","requestId":"req_dbf458ecd6f367662cb917a5","method":"GET","path":"/products/prd_1","endpoint":"GetProduct","routeTemplate":"/products/:productId","status":200,"terminalNode":"to_content","durationMs":0.889}
```

  Set `SHOP_LOG_FORMAT=text` for lines that are easier for a person to read, or `SHOP_LOG_FORMAT=logfmt`:

```text
2026-12-08T10:15:00.123Z INFO  req_dbf458ecd6f367662cb917a5 GET /products/prd_1 product.read productId=prd_1
```

## Explore requests with cadence dev

`cadence dev` serves the app with the dev root, reloads it when a Dart file changes, and serves the trace explorer:

```sh
cd examples/shop/shop_service
dart run cadence_cli:cadence dev
```

The output ends with the two addresses:

```text
Listening on http://localhost:8080
Explorer: http://localhost:8080/_cadence
```

Open the explorer in a browser to see the trace of each request: why it got its status, its path through the decision diagram, its issues and its unit of work. For each response with a status of 400 or more, the console also prints a link to the trace. [The explorer](../../documentation/operations/traces.md#the-explorer) describes each view.

The shop has no jobs, so the Jobs and Outbox views are empty. The `cadence dev` callers use the tokens of the dev authenticator, for example `Authorization: Bearer local-publisher`.

Two commands use the explorer from a second terminal: `cadence trace <requestId>` writes a trace as text, and `cadence explain` sends a [dry run](../../documentation/operations/traces.md#a-dry-run), which stops before the handler and changes nothing. Try it with a body that is not correct, and the trace shows each issue at its pointer.

```sh
echo '{"sku":""}' > body.json
dart run cadence_cli:cadence explain POST /products --body body.json --token local-publisher
```

## Walkthrough

The examples use `localhost:8080`. The responses below are real, but the long list of security headers is left out. Each response has these headers:

| Header | Why |
|---|---|
| `x-request-id` | The id of the request. The same id is in the log line and in each problem |
| `vary: Accept` | The format of the body depends on `Accept` |
| `content-security-policy`, `x-content-type-options`, `referrer-policy`, `cross-origin-opener-policy`, … | The secure defaults of `SecurityPolicy.strict()` |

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

### Search products

`GET /products` gives the published products. Each parameter is in the query string, and each one is optional:

| Parameter | Rule | Default |
|---|---|---|
| `q` | A text of 1 to 100 characters. The SKU, the name or the description must contain it, in any case | none |
| `minPrice`, `maxPrice` | An amount with two decimal places, for example `20.00`. Each one needs `currency` | none |
| `currency` | An ISO 4217 code, for example `EUR` | all currencies |
| `sort` | `name`, `price` (low to high) or `-price` (high to low) | `name` |
| `limit` | A number from 1 to 50 | `20` |
| `include` | `images`, `availability`, or both with a comma between them | none |

```sh
curl -s 'localhost:8080/products?currency=EUR&minPrice=20.00&sort=-price&limit=5'
```

```json
{"items":[{"id":"prd_2","sku":"CHAIR-01","name":"Oak chair","description":null,"price":{"amount":"129.00","currency":"EUR"},"images":null,"updatedAt":"2026-12-01T00:00:00.000Z"}]}
```

`curl -s localhost:8080/products` gives the lamp and the chair. The draft and the discontinued product are not public, so a search does not find them. The products that you make with `"status":"published"` are in the result too.

The parameters are checked in two steps.

1. **The contract** (`IncomingSearchProducts` in `shop_contracts`) checks each parameter alone. A query string has only texts, so the contract also changes each text into its type: `limit` becomes an `int`, and `sort` becomes a `ProductSort`. A parameter that the contract does not know is an issue too (`strictQuery: true`). All issues come back in one `422`, and the handler does not run:

   ```sh
   curl -s 'localhost:8080/products?q=&limit=500&sort=cheapest&colour=red'
   ```

   | Pointer | Code | Message |
   |---|---|---|
   | `/query/q` | `cadence.too_small` | Must be at least 1 character |
   | `/query/sort` | `cadence.not_one_of` | Must be one of: name, price, -price |
   | `/query/limit` | `cadence.too_large` | Must be at most 50 |
   | `/query/colour` | `cadence.unknown_field` | Unknown field |

2. **The handler** (`toProductSearch`) checks the rules that use two parameters: a price needs a currency, and `minPrice` must not be more than `maxPrice`. It also gives all its issues at once, as `cadence.inconsistent` with the name of the rule:

   ```sh
   curl -s 'localhost:8080/products?minPrice=50.00&maxPrice=10.00'
   ```

   | Pointer | Rule | Fields |
   |---|---|---|
   | `/query/minPrice` | `price_needs_currency` | `minPrice`, `currency` |
   | `/query/maxPrice` | `price_needs_currency` | `maxPrice`, `currency` |
   | `/query/minPrice` | `min_not_above_max` | `minPrice`, `maxPrice` |

A search has no pages. It gives at most `limit` products and no cursor. For pages, use [List products](#list-products).

### List products

`GET /catalog` gives the published products a page at a time, with this convention:

| Parameter | Rule | Default |
|---|---|---|
| `limit` | A number from 1 to 50 | `20` |
| `sort` | `name` or `updatedAt`, with `-` for the reverse order. The product id breaks a tie | `-updatedAt` |
| `filter[currency]` | `eq` or `in`, for example `filter[currency][in]=EUR,USD` | none |
| `filter[name][prefix]` | The start of the name. Upper and lower case are different | none |
| `cursor` | The `next` or the `prev` cursor of a page | none |

```sh
curl -s -i 'localhost:8080/catalog?limit=1&sort=name'
```

```text
HTTP/1.1 200 OK
link: </catalog?limit=1&sort=name&cursor=eyJ2IjoxLCJl…>; rel="next"

{"items":[{"id":"prd_1","sku":"LAMP-01","name":"Desk lamp",…}],"page":{"limit":1,"next":"eyJ2IjoxLCJl…","prev":null}}
```

Send the cursor with the same `sort` and filters to get the next page: the lamp is followed by the chair, and that page has a `prev` cursor and no `next`. The cursor is signed and bound to the query, so a cursor with another sort is `422` with `cadence.cursor_mismatch`. Each process of the server signs with a random key, so a cursor stops working when the server stops.

The store reads one row more than the limit to know if there is a next page. In memory, `listInMemory` pages the rows; on Postgres, `PgKeyset` writes the `ORDER BY` and the boundary after the cursor, and `PgFilter` writes the filters, both with parameters. A product that another request inserts while a client reads the pages does not move the boundary, so no product comes two times and no product is missed.

### Make a product

Only catalog staff can make, change, delete or export a product. The local server knows one bearer token for each catalog role. The tokens are fixed texts for a local machine only:

| Token | Role | Can make a draft | Can publish |
|---|---|---|---|
| `local-viewer` | viewer | no | no |
| `local-editor` | editor | yes | no |
| `local-publisher` | publisher | yes | yes |
| `local-admin` | admin | yes | yes |

A role that can make a draft can also change and delete a draft. To change, delete or publish a published product, and to export the products, the role must be able to publish.

`POST /products` with a JSON body. `sku`, `name`, `price` and `supplierId` are required. `description` is optional. `status` is `draft` (the default) or `published`. `images` is a list of ten or fewer HTTPS images, and a published product needs one image or more:

```sh
curl -i -X POST localhost:8080/products \
  -H 'Authorization: Bearer local-publisher' \
  -H 'Content-Type: application/json' \
  -d '{"sku":"DESK-01","name":"Standing desk","price":{"amount":"349.00","currency":"EUR"},"supplierId":"4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c","status":"published","images":[{"url":"https://cdn.example/desk.jpg","alt":"The desk"}]}'
```

```http
HTTP/1.1 201 Created
content-type: application/json
location: /products/prd_3
etag: "prd_3.1"
vary: Accept
x-request-id: req_91a2b88d9e64102a6ce883e5

{"id":"prd_3","sku":"DESK-01","name":"Standing desk","description":null,"price":{"amount":"349.00","currency":"EUR"},"images":[{"url":"https://cdn.example/desk.jpg","alt":"The desk"}],"updatedAt":"2026-12-07T12:44:30.005306Z"}
```

Things to notice:

- **The store makes the id**, the version (`1`) and the times. The first new product is `prd_3`, because the seed uses `prd_1` and `prd_2`.
- **`Location` and `ETag`** tell the client where the product is and which version it has. `GET /products/prd_3` gives the same `ETag`.
- **The incoming shape is not the outgoing shape.** The client sends `supplierId` and `status`, but a response never shows them. `IncomingCreateProduct` and `OutgoingProduct` are two contracts, so each can change on its own.
- **A draft is not public.** Without `"status":"published"`, the product is made, but `GET` gives `404`.
- **The permission depends on the body.** With `local-editor`, the same request gives `403` with `cadence.forbidden` at `/body/status`, because an editor can make only drafts. With no token, the response is `401`.
- **The supplier must exist and be active.** An unknown `supplierId` gives `400` with `shop.unknown_supplier`. The supplier `9b8e7d6c-5a4f-4e3d-8c2b-1a0f9e8d7c6b` is not active, so it gives `409` with `shop.supplier_inactive`. If the issues have a `400` and a `409`, the status is `400`, and the response has all the issues.

A SKU that another product has gives `409`. The issue points to the field, and `ShopIssueMessages` gives it its message:

```sh
curl -i -X POST localhost:8080/products \
  -H 'Authorization: Bearer local-publisher' \
  -H 'Content-Type: application/json' \
  -d '{"sku":"LAMP-01","name":"Lamp","price":{"amount":"1.00","currency":"EUR"},"supplierId":"4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c"}'
```

```http
HTTP/1.1 409 Conflict
content-type: application/problem+json

{"type":"about:blank","title":"The request conflicts with the current state","status":409,"requestId":"req_425a4373e0bd247a15a8cd4f","issues":[{"code":"shop.sku_taken","source":"body","pointer":"/body/sku","message":"Another product has the SKU LAMP-01","params":{"sku":"LAMP-01"}}]}
```

A bad body gives **all** its problems in one `422`, also a field that the contract does not know:

```sh
curl -i -X POST localhost:8080/products \
  -H 'Authorization: Bearer local-publisher' \
  -H 'Content-Type: application/json' \
  -d '{"sku":"desk","price":{"amount":"349","currency":"EUR"},"supplierId":"nope","status":"discontinued","colour":"red"}'
```

| Pointer | Code | Message |
|---|---|---|
| `/body/sku` | `cadence.invalid_format` | Must be a sku |
| `/body/name` | `cadence.required` | Required |
| `/body/price/amount` | `cadence.invalid_format` | Must be an amount |
| `/body/supplierId` | `cadence.invalid_format` | Must be a UUID |
| `/body/status` | `cadence.not_one_of` | Must be one of: draft, published |
| `/body/colour` | `cadence.unknown_field` | Unknown field |

No body gives `422` with `cadence.required` at `/body`. A body that is not JSON, for example `Content-Type: text/plain`, gives `415`.

### Retry with an idempotency key

A client that gets no response does not know if the product was made. If it sends the request again, it can make the product two times, or get a `409`. An `Idempotency-Key` header makes a retry safe. Use a new random UUID for each new product, and the same key for each retry of it:

```sh
curl -i -X POST localhost:8080/products \
  -H 'Authorization: Bearer local-publisher' \
  -H 'Content-Type: application/json' \
  -H 'Idempotency-Key: 4f9c2a3e-6b1d-4f0e-9d0a-2f5a7c1e8b11' \
  -d '{"sku":"DESK-02","name":"Sitting desk","price":{"amount":"199.00","currency":"EUR"},"supplierId":"4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c"}'
```

The first request makes the product. Send the same command again, and the engine replays the stored `201`, with `idempotent-replayed: true`. The handler does not run again, so the store has one product:

```http
HTTP/1.1 201 Created
content-type: application/json
location: /products/prd_3
etag: "prd_3.1"
idempotent-replayed: true
x-request-id: req_cd72047fd23fbe5c85c538fa

{"id":"prd_3","sku":"DESK-02","name":"Sitting desk","description":null,"price":{"amount":"199.00","currency":"EUR"},"images":[],"updatedAt":"2026-12-07T13:45:41.087154Z"}
```

The same key with a different body, for example `"amount":"149.00"`, is a mistake of the client. It gives `422`:

```http
HTTP/1.1 422 Unprocessable Content
content-type: application/problem+json

{"type":"about:blank","title":"The request cannot be processed","status":422,"requestId":"req_8dfbedcb785bee5d542fd7c1","issues":[{"code":"cadence.idempotency_key_reused","source":"header","pointer":"/header/idempotency-key","message":"The idempotency key was used for a different request"}]}
```

The key is optional. The same body with no key is a new request, and the SKU is now taken:

```http
HTTP/1.1 409 Conflict
content-type: application/problem+json

{"type":"about:blank","title":"The request conflicts with the current state","status":409,"requestId":"req_c97a7d17357ba83a38af4610","issues":[{"code":"shop.sku_taken","source":"body","pointer":"/body/sku","message":"Another product has the SKU DESK-02","params":{"sku":"DESK-02"}}]}
```

Things to notice:

- **The engine does the work.** `CreateProduct` declares `Idempotency.optional()`, and the handler has no code for keys. The engine fingerprints the request, claims the key, and stores the `201` in the same transaction as the product.
- **A failure frees the key.** A `4xx` or `5xx` rolls back the transaction, and the claim goes with it. The client can try again with the same key.
- **A concurrent retry gets `409`.** While the first request runs, the same key gives `409` with `cadence.idempotency_in_progress` and `Retry-After: 1`.
- **A short key is a `422`.** A key must have 16 to 255 characters, for example a UUID. `Idempotency-Key: abc` gives `cadence.too_small` at `/header/idempotency-key`.
- **Each caller has its own keys.** The scope of a key is the subject of the caller, so the same key from `local-editor` and `local-publisher` is two different keys.

### Change a product

`PUT /products/:productId` replaces the name, the description, the price and the status. The SKU and the supplier do not change. The `status` can also be `discontinued`.

The request **must** say which version it changes. Send the `ETag` of your last `GET` in `If-Match`. Without it, the engine answers `428` before it reads the store:

```sh
curl -i -X PUT localhost:8080/products/prd_1 \
  -H 'Authorization: Bearer local-publisher' \
  -H 'Content-Type: application/json' \
  -d '{"name":"Desk lamp, brass","price":{"amount":"24.95","currency":"EUR"},"status":"published"}'
```

```http
HTTP/1.1 428 Precondition Required
content-type: application/problem+json

{"type":"about:blank","title":"A precondition is required","status":428,"requestId":"req_2af109db768360236be652e4","issues":[{"code":"cadence.precondition_required","source":"header","pointer":"/header/if-match","message":"The If-Match header is required","params":{"header":"If-Match"}}]}
```

With the current `ETag`, the product changes, and the response has the new `ETag` and `Last-Modified`:

```sh
curl -i -X PUT localhost:8080/products/prd_1 \
  -H 'Authorization: Bearer local-publisher' \
  -H 'Content-Type: application/json' \
  -H 'If-Match: "prd_1.1"' \
  -d '{"name":"Desk lamp, brass","price":{"amount":"24.95","currency":"EUR"},"status":"published"}'
```

```http
HTTP/1.1 200 OK
content-type: application/json
etag: "prd_1.2"
last-modified: Mon, 07 Dec 2026 12:48:45 GMT

{"id":"prd_1","sku":"LAMP-01","name":"Desk lamp, brass","description":null,"price":{"amount":"24.95","currency":"EUR"},"images":null,"updatedAt":"2026-12-07T12:48:45.989286Z"}
```

Send the same request again. `"prd_1.1"` is old now, so the engine answers `412`, and the product does not change. Two clients that edit the same product cannot overwrite each other: the second one gets `412`, does a new `GET`, and decides again.

```http
HTTP/1.1 412 Precondition Failed
content-type: application/problem+json

{"type":"about:blank","title":"A precondition failed","status":412,"requestId":"req_89c49490ba732875e91a47c9","issues":[{"code":"cadence.precondition_failed","source":"header","pointer":"/header/if-match","message":"The If-Match condition failed","params":{"header":"If-Match"}}]}
```

The version is checked two times:

1. The engine compares `If-Match` with the `ETag` of the product that `load` found. Most old requests stop here.
2. `ProductStore.update` compares the version again when it writes. This catches a change between `load` and the write.

Other answers: a missing product is `404`, and a discontinued product is `410`. A draft can change, so the shop can prepare a product before it is public. `If-Match: *` matches any product that is there.

### Change some fields of a product

`PATCH /products/:productId` takes a JSON merge patch. A field that the patch does not name keeps its value, and `null` clears the description. `If-Match` is optional here:

```sh
curl -i -X PATCH localhost:8080/products/prd_1 \
  -H 'Authorization: Bearer local-publisher' \
  -H 'Content-Type: application/merge-patch+json' \
  -d '{"price":{"amount":"21.95","currency":"EUR"}}'
```

The response is `200` with the product and its new `ETag`. A price needs its amount and its currency together, so a patch with only one of them gives `422`.

### Delete a product

`DELETE /products/:productId` also requires `If-Match`, so a client cannot delete a version that it did not see. Without it, the answer is `428`, the same as for `PUT`. With the current `ETag`, the product is deleted:

```sh
curl -i -X DELETE localhost:8080/products/prd_2 -H 'Authorization: Bearer local-publisher' -H 'If-Match: "prd_2.1"'
```

```http
HTTP/1.1 204 No Content
x-request-id: req_77835e152571d854ef86be71
```

After that, `GET /products/prd_2` gives `404`. A second `DELETE` also gives `404`: the product is not there, so there is nothing to compare with `If-Match`. An old `ETag` gives `412`, and a discontinued product gives `410`.

`DeleteProduct` uses the same `ResourceHandler` steps as `UpdateProduct`. Only `handleFound` is different: it calls `ProductStore.delete`, which compares the version again before it removes the row.

`Endpoint.delete` does not require `If-Match` by default. `deleteProduct` sets `preconditions: Preconditions.ifMatchRequired`.

### Each request is a transaction

Each request runs in a transaction of `MemoryDatabase`, the database in memory of the shop. The engine begins the transaction before the handler, and commits or rolls back after it:

- If the reply is `2xx` or `3xx`, the engine commits. The next request sees the writes.
- If the reply is `4xx` or `5xx`, or the handler throws, the engine rolls back. No write stays.
- If another request changed the same row first, the commit gives `Conflict(reason: 'concurrent_update')`. The engine then runs the request again from the start, a maximum of 3 times. If all attempts fail, the client gets `409` with `Retry-After`.

`buildShopApp` connects the database to the engine with a `TransactionUnitOfWork`:

```dart
final shopWork = TransactionUnitOfWork<ShopRoot, ShopDeps, MemoryTransaction>(
  begin: (root, options) async => Pass(root.database.begin()),
  bind: ShopDeps.bound,
  commit: (transaction) async => transaction.commit(),
  rollback: (transaction) async => transaction.rollback(),
  unbound: ShopDeps.unbound,
);
```

`ShopDeps.bound` gives the handler a `ProductStore` on the rows of the transaction. The store calls `work.check()` before each call, so a store that a handler keeps after its request gives `WorkClosed` and does not write.

A transaction reads the rows as they were at `begin`, and writes to its own copy. At the commit, `MemoryDatabase` compares a stamp of each written row with the stamp at `begin`. It also refuses a SKU that another committed row has, the same as a unique index. A database server does the same work, and `PgUnitOfWork` of `cadence_sql` does it on Postgres. The handlers do not change.

The idempotency keys are in the same database, in their own table. `InMemoryIdempotencyStore` writes a claim and the stored response in the transaction of the request, so a rollback also drops the claim. A claim locks its key until the commit or the rollback, the same as a row lock: another request with the same key gets `409 IdempotencyInProgress`. The store passes the conformance suite of `cadence_test`.

The transaction also follows the `WorkOptions` that the engine gives to `begin`:

- **Read-only.** A `GET` or a `HEAD` route is read-only by default. Its stores refuse each write, the same as a database refuses an `INSERT` in a read-only transaction. A handler that writes by mistake gives `500`, so a test finds the mistake.
- **Time limit.** The engine gives the time that is left until the deadline of the request, or a shorter `timeout` of the route. After that time, the stores refuse each call with `DeadlineExceeded`, and the commit fails. A slow request does not keep a transaction open after the client stopped waiting.
- **Isolation.** The default is `repeatableRead`: each read sees the rows at `begin`. A route can choose another level, for example `Route.of(…, work: const WorkOptions(isolation: Isolation.serializable))`:

  | Level | The reads see | The commit is refused with `concurrent_update` when |
  |---|---|---|
  | `readCommitted` | Each commit before the read | Another commit changed a written row after the last read |
  | `repeatableRead` | The rows at `begin` | Another commit changed a written row after `begin` |
  | `serializable` | The rows at `begin` | The same, or the transaction wrote and another commit changed a row that it read. A search reads the whole table |

  The engine runs a refused request again, so the client sees one response. [`test/memory_database_test.dart`](shop_service/test/memory_database_test.dart) shows the read that each level allows and the commit that it refuses.

Each request writes its options to the trace, for example `{"scope":"request","readOnly":true,"timeoutMs":29999}` for `GetProduct`.

You cannot see a rollback with curl, because the shop handlers fail before they write. [`test/build_shop_app_test.dart`](shop_service/test/build_shop_app_test.dart) has a handler that writes and then fails, and shows that the product is not there after the `409`.

### Two requests at the same time

A request on a local machine is fast, so two requests seldom overlap. Set `SHOP_COMMIT_DELAY_MS` to make each commit wait. Then start the server again:

```sh
SHOP_COMMIT_DELAY_MS=2000 dart run bin/server.dart
```

On PowerShell, use `$env:SHOP_COMMIT_DELAY_MS = '2000'` first. In a second terminal, send two changes of the lamp at the same time. Both requests have the same `If-Match`:

```sh
curl -i -X PUT localhost:8080/products/prd_1 \
  -H 'Authorization: Bearer local-publisher' \
  -H 'Content-Type: application/json' \
  -H 'If-Match: "prd_1.1"' \
  -d '{"name":"Brass lamp","price":{"amount":"24.95","currency":"EUR"},"status":"published"}' &
curl -i -X PUT localhost:8080/products/prd_1 \
  -H 'Authorization: Bearer local-publisher' \
  -H 'Content-Type: application/json' \
  -H 'If-Match: "prd_1.1"' \
  -d '{"name":"Steel lamp","price":{"amount":"24.95","currency":"EUR"},"status":"published"}' &
wait
```

The first request changes the lamp:

```http
HTTP/1.1 200 OK
content-type: application/json
etag: "prd_1.2"
x-request-id: req_e87ee39a63c969cb49c60ff5

{"id":"prd_1","sku":"LAMP-01","name":"Brass lamp","description":null,"price":{"amount":"24.95","currency":"EUR"},"images":null,"updatedAt":"2026-12-07T13:54:42.582843Z"}
```

The second request gives `412`:

```http
HTTP/1.1 412 Precondition Failed
content-type: application/problem+json

{"type":"about:blank","title":"A precondition failed","status":412,"requestId":"req_1b209d080feb23ef0ad16881","issues":[{"code":"cadence.precondition_failed","source":"header","pointer":"/header/if-match","message":"The If-Match condition failed","params":{"header":"If-Match"}}]}
```

The server log shows the two requests:

```json
{"time":"2026-12-07T13:54:44.595414Z","level":"info","message":"200 at to_content","requestId":"req_e87ee39a63c969cb49c60ff5","endpoint":"UpdateProduct","routeTemplate":"/products/:productId","status":200,"terminalNode":"to_content","durationMs":2023.058}
{"time":"2026-12-07T13:54:44.893766Z","level":"warn","message":"412 at has_if_match","requestId":"req_1b209d080feb23ef0ad16881","endpoint":"UpdateProduct","routeTemplate":"/products/:productId","status":412,"terminalNode":"has_if_match","durationMs":2039.013}
```

What happened:

1. Both requests read version `1` of the lamp, so both passed `If-Match: "prd_1.1"`. Both wrote in their own transaction.
2. The first commit applied the change. The lamp is now version `2`.
3. The second commit found that the lamp changed after its `begin`, and gave `Conflict(reason: 'concurrent_update')`.
4. The engine rolled back the second transaction, and ran the request again in a new transaction. The trace has the note `work.retry: 1`.
5. The retry read version `2`, so `If-Match: "prd_1.1"` failed with `412`. The client did not lose the first change, and the lamp is the brass lamp.

The second request has a `412` after 2 seconds: the time of the wait at the first commit. [`test/build_shop_app_test.dart`](shop_service/test/build_shop_app_test.dart) checks the same steps, and the `work.retry` note.

### A route with no transaction

`GET /exports/products` gives each product, also the draft and the discontinued product, with its state and its version:

```sh
curl -s localhost:8080/exports/products -H 'Authorization: Bearer local-publisher'
```

```json
{"items":[{"id":"prd_1","sku":"LAMP-01","name":"Desk lamp","status":"published","price":{"amount":"19.95","currency":"EUR"},"version":1,"updatedAt":"2026-12-01T00:00:00.000Z"},{"id":"prd_2","sku":"CHAIR-01","name":"Oak chair","status":"published","price":{"amount":"129.00","currency":"EUR"},"version":1,"updatedAt":"2026-12-01T00:00:00.000Z"},{"id":"prd_draft","sku":"SOFA-01","name":"Sofa","status":"draft","price":{"amount":"899.00","currency":"EUR"},"version":1,"updatedAt":"2026-12-01T00:00:00.000Z"},{"id":"prd_old","sku":"STOOL-01","name":"Stool","status":"discontinued","price":{"amount":"45.00","currency":"EUR"},"version":1,"updatedAt":"2026-12-01T00:00:00.000Z"}]}
```

The route has `work: const WorkOptions(scope: WorkScope.none)`. The engine does not begin a transaction for the request, so the handler gets the stores of `ShopDeps.unbound`. These stores read the committed rows. The startup listing names each route with no unit of work, and the trace has the note `work.scope: none`.

Use `WorkScope.none` for a long read that must not hold a transaction, for example an export or a report:

- **No snapshot.** Each call of a store reads the rows as they are now. A long read on a database server does not keep old rows for its snapshot.
- **No rollback.** Nothing can drop a write, so do not write in such a route. A route that writes uses the default scope, `request`.
- **No idempotency keys.** An endpoint with keys needs a unit of work, so `App.build` refuses keys on such a route.

A write that is not committed is not in the export. [`test/export_products_test.dart`](shop_service/test/export_products_test.dart) shows it.

### An event after the commit

When `CreateProduct` makes a product, the handler records the event `ProductCreated`. It does not publish it. The engine adds the event to the table `outbox` in the same transaction as the product. After the response, it publishes the event, and marks the entry as delivered. The server writes each published event to its log.

Make a product, as in [Make a product](#make-a-product). The log of the server has the request, and then the event:

```json
{"time":"2026-12-07T14:31:21.160128Z","level":"info","message":"201 at to_content","requestId":"req_1c2b9e056b7450d0c12cda1c","endpoint":"CreateProduct","routeTemplate":"/products","status":201,"terminalNode":"to_content","durationMs":11.23}
{"time":"2026-12-07T14:31:21.162632Z","level":"info","message":"Published an event.","topic":"product.created","eventId":"01M98EN5T6Y56HQ4SBGRX6X2EM","data":{"productId":"prd_3","sku":"DESK-01","name":"Standing desk","status":"published"}}
```

Send the same body again. The SKU is taken, so the response is `409`, and the transaction rolls back. The log has the request, and no event:

```json
{"time":"2026-12-07T14:31:21.203686Z","level":"info","message":"409 at handle","requestId":"req_3fbd1fe28bd50c2c50c76c46","endpoint":"CreateProduct","routeTemplate":"/products","status":409,"terminalNode":"handle","durationMs":4.355}
```

A retry with an idempotency key does not publish a second event. Send this command two times:

```sh
curl -i -X POST localhost:8080/products \
  -H 'Authorization: Bearer local-publisher' \
  -H 'Content-Type: application/json' \
  -H 'Idempotency-Key: 7d3e9b2a-5c1f-4a8e-b6d0-2e4f6a8c0b13' \
  -d '{"sku":"DESK-03","name":"Corner desk","price":{"amount":"259.00","currency":"EUR"},"supplierId":"4f1c2a9e-8b3d-4c6e-9a7f-1d2e3f4a5b6c"}'
```

The first request makes `prd_4` and publishes one event. The second request gets the stored `201`, with `idempotent-replayed: true`. The handler does not run again, so it records no event:

```json
{"time":"2026-12-07T14:31:21.250805Z","level":"info","message":"201 at to_content","requestId":"req_512d79c872904cda6db17518","endpoint":"CreateProduct","routeTemplate":"/products","status":201,"terminalNode":"to_content","durationMs":11.915}
{"time":"2026-12-07T14:31:21.252312Z","level":"info","message":"Published an event.","topic":"product.created","eventId":"01M98EN5X0GE61XMD6SR07B43V","data":{"productId":"prd_4","sku":"DESK-03","name":"Corner desk","status":"draft"}}
{"time":"2026-12-07T14:31:21.289442Z","level":"info","message":"201 at check_idempotency","requestId":"req_93dba01ec17b6aa50555bb0e","endpoint":"CreateProduct","routeTemplate":"/products","status":201,"terminalNode":"check_idempotency","durationMs":1.83}
```

Things to notice:

- **The handler records, the engine delivers.** [`shop_effects.dart`](shop_service/lib/shop_effects.dart) registers `ProductCreated` with `EffectRoute.outbox(eager: true)`. The handler only calls `ctx.effects.record`, so a test of the handler needs no event bus.
- **No event without the product.** The entry and the product commit together, or roll back together. A `409` or a `500` leaves no entry, so no consumer hears of a product that is not there.
- **The relay is the safety net.** If the publish after the response fails, the entry stays `pending`. `bin/server.dart` gives `serveShelf` a `relay: RelayOptions(...)`, so an `OutboxRelay` runs in the same process. Every 5 seconds it claims the entries that are due, and it publishes each one in its own transaction. It waits 30 seconds (`eagerGrace`) before it claims an eager entry, so it does not race the publish after the response. When a batch has entries, the relay writes a line `Outbox relay: RelayReport(...)` with the counts. If the server stops in a delivery, the entry keeps its lease, and the relay claims it again after the next start.
- **At least once.** The relay can publish an event a second time, for example if the process stops after the publish and before the commit. The `eventId` is the same on each try, so a consumer can find a repeated event.
- **The event has a contract.** [`ProductCreated`](shop_contracts/lib/products/product_created.dart) is in `shop_contracts`, so a consumer can parse it. The contract snapshot keeps it in `@events`. A change that breaks a consumer, or that breaks an entry that is already in the outbox, fails the snapshot test.
- **Webhooks for the customers.** A root with [`ShopWebhooks`](shop_service/lib/shop_webhooks.dart) also sends `product.changed` to the webhook subscriptions of each changed product, signed as Standard Webhooks. `UpdateProduct` and `PatchProduct` record the event, and the relay gives it to the jobs of `cadence_webhooks`. The servers of the shop have no job store, so they send no webhook. The test gives one.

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
HTTP/1.1 422 Unprocessable Content
content-type: application/problem+json

{"type":"about:blank","title":"The request cannot be processed","status":422,"requestId":"req_e134e20212ea45a002b332f9","issues":[
  {"code":"cadence.invalid_format","source":"path","pointer":"/path/productId","message":"Must be a product id","params":{"format":"pattern","name":"product_id"},"received":"lamp"},
  {"code":"cadence.not_one_of","source":"query","pointer":"/query/include/1","message":"Must be one of: images, availability","params":{"allowed":["images","availability"]},"received":"bogus"}]}
```

(The body is one line. It is split here to make it easier to read.)

The engine answers some requests before any handler runs:

```sh
curl -i localhost:8080/orders/1                  # 404, "The route does not exist"
curl -i -X POST localhost:8080/products/prd_1    # 405, with allow: GET, PUT, PATCH, DELETE, HEAD, OPTIONS
curl -i -X OPTIONS localhost:8080/products/prd_1 # 204, with allow: GET, PUT, PATCH, DELETE, HEAD, OPTIONS
```

### Stop old clients

Sometimes a client must upgrade before it can use the service again, for example a mobile app with a bug. The shop does this with its own interceptor, [`MinimumVersionInterceptor`](shop_service/lib/minimum_version_interceptor.dart), with no change to the engine. It runs before the route, for each request with a route:

```dart
MinimumVersionInterceptor<ShopRoot>(
  minimumOf: (root) => root.minimumClientVersion,
  encoder: ReplyEncoder(codecs, messages: const ShopIssueMessages()),
  allowMissing: false,   // true lets a client that is older than the header continue
  skip: {},              // the names of the endpoints to leave out, for example a health check
)
```

Start the server with a minimum:

```sh
SHOP_MINIMUM_CLIENT_VERSION=3 dart run bin/server.dart
```

A client that sends version `2`, or no `Api-Version`, gets `400` with the issue `shop.client_upgrade_required`:

```sh
curl -i -H 'Api-Version: 2' localhost:8080/products/prd_1
```

```http
HTTP/1.1 400 Bad Request
content-type: application/problem+json

{"type":"about:blank","title":"The request is invalid","status":400,"requestId":"req_5c0e4f2a9b7d13e86a4f0c21","issues":[{"code":"shop.client_upgrade_required","source":"header","pointer":"/header/api-version","message":"Upgrade the app to version 3 or later","params":{"minimum":3,"version":2}}]}
```

A client at version `3` or later gets the product:

```sh
curl -i -H 'Api-Version: 3' localhost:8080/products/prd_1   # 200
```

The status is `400`, not `426 Upgrade Required`: RFC 9110 keeps `426` for a change of protocol, with an `Upgrade` header. A value that is not a whole number also gets `400`.

This is not the same as removing a version from the `VersionPolicy` of the app. The policy ends one version of the API for all clients. The interceptor stops old builds of a client, and the API stays the same.

### On Postgres

The shop runs in memory by default. If `DATABASE_URL` has a value, the shop uses that Postgres database. The shop
does not change the database: apply the files of [`shop_service/migrations`](shop_service/migrations) with Flyway, or
with another migration tool, before the first start. On a dev database, also apply
[`shop_service/dev_data`](shop_service/dev_data), which adds the seed data.

If you have Docker or Podman, [`compose.yaml`](compose.yaml) starts Postgres and applies both folders with Flyway:

```sh
cd examples/shop
docker compose up -d
cd shop_service
DATABASE_URL='postgresql://postgres:dev@127.0.0.1:5432/postgres?sslmode=disable' dart run bin/server.dart
```

With no container runtime, install Postgres and the [Flyway command line](https://flywaydb.org),
and run `flyway migrate` with `-locations=filesystem:migrations,filesystem:dev_data` in `shop_service`.

### On SQLite

If `DATABASE_PATH` has a value, and `DATABASE_URL` has none, the shop uses that SQLite file. The tables are in
[`shop_service/sqlite/migrations`](shop_service/sqlite/migrations), and the seed data is in
[`shop_service/sqlite/dev_data`](shop_service/sqlite/dev_data). SQLite is in the package `sqlite3`, so you install
nothing more. Apply the files with Flyway, or with the `sqlite3` command line:

```sh
cd examples/shop/shop_service
mkdir -p data
cat sqlite/migrations/*.sql sqlite/dev_data/*.sql | sqlite3 data/shop.db
DATABASE_PATH=data/shop.db dart run bin/server.dart
```

A request that writes waits for the one write connection of SQLite, and a read does not wait. See
[SQLite](../../documentation/runtimes/sqlite.md).

### Seed data

`localRoot` in [`shop_service/lib/local_root.dart`](shop_service/lib/local_root.dart) fills the memory database at
each start. `dev_data/R__seed.sql` gives the same data to a Postgres database, and `sqlite/dev_data/R__seed.sql`
to a SQLite file:

| Id | Product | Status | `GET /products/:id` |
|---|---|---|---|
| `prd_1` | Desk lamp, `LAMP-01`, 19.95 EUR | published | `200` |
| `prd_2` | Oak chair, `CHAIR-01`, 129.00 EUR, no description | published | `200` |
| `prd_draft` | Sofa, `SOFA-01` | draft | `404` |
| `prd_old` | Stool, `STOOL-01` | discontinued | `410` |

Each seed product has version `1` and was last changed at `2026-12-01T00:00:00Z`. Thus its `ETag` is `"<id>.1"`.

## How the code is laid out

To read the code, start with the comment at the top of
[`shop_service.dart`](shop_service/lib/shop_service.dart). It follows one request through the service, and names
the file of each step. [`shop_contracts.dart`](shop_contracts/lib/shop_contracts.dart) does the same for the
contracts. Each file starts with a comment that tells where it fits.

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
7. [`lib/products/product_store.dart`](shop_service/lib/products/product_store.dart) has the `ProductStore` interface and `InMemoryProductStore`. The memory store keeps rows and parses them with the same row rules as a database store.

The other files:

| File | What it does |
|---|---|
| [`lib/shop_root.dart`](shop_service/lib/shop_root.dart) | `ShopRoot`: the objects that live as long as the process, for example the database |
| [`lib/shop_deps.dart`](shop_service/lib/shop_deps.dart) | `ShopDeps`: what a handler gets for one request. `ShopDeps.bound` uses the transaction. `ShopDeps.fake` is for tests |
| [`lib/local_root.dart`](shop_service/lib/local_root.dart) | The root for a local machine, with the seed data |
| [`lib/memory_database.dart`](shop_service/lib/memory_database.dart) | `MemoryDatabase` and `MemoryTransaction`: the rows in memory, with a table for each store, a commit, a rollback and a check for a concurrent update |
| [`lib/memory_guard.dart`](shop_service/lib/memory_guard.dart) | `MemoryGuard`: the check of a transaction before each call of a store, for `readOnly`, the time limit and the isolation |
| [`lib/in_memory_idempotency_store.dart`](shop_service/lib/in_memory_idempotency_store.dart) | `InMemoryIdempotencyStore`: the idempotency keys in the transaction of the request, with a lock for each claimed key |
| [`lib/in_memory_outbox_store.dart`](shop_service/lib/in_memory_outbox_store.dart) | `InMemoryOutboxStore`: the outbox entries in the table `outbox`, with the claims, the leases and the ordering keys of the relay |
| [`lib/shop_effects.dart`](shop_service/lib/shop_effects.dart) | `shopEffects`: how the shop delivers each effect. `ProductCreated` goes through the outbox, and the engine publishes it after the response |
| [`lib/events/event_bus.dart`](shop_service/lib/events/event_bus.dart) | `EventBus`, and `LogEventBus`, which writes each event to the log of the server |
| [`shop_contracts/lib/products/product_created.dart`](shop_contracts/lib/products/product_created.dart) | The event `ProductCreated` and its contract |
| [`shop_contracts/lib/products/create_product.dart`](shop_contracts/lib/products/create_product.dart) | The endpoint `CreateProduct`, its incoming contract, and the domain kind `SkuTaken` |
| [`lib/products/create_product_handler.dart`](shop_service/lib/products/create_product_handler.dart) | An `ActionHandler`: it changes the request into a `NewProduct`, calls `ProductStore.create`, and gives the `201` |
| [`shop_contracts/lib/products/update_product.dart`](shop_contracts/lib/products/update_product.dart) | The endpoint `UpdateProduct` and its incoming contract. `Endpoint.put` requires `If-Match` by default |
| [`lib/products/update_product_handler.dart`](shop_service/lib/products/update_product_handler.dart) | A `ResourceHandler`: `load`, `etag` and `lastModified` let the engine check `If-Match`. `handleFound` calls `ProductStore.update` |
| [`shop_contracts/lib/products/delete_product.dart`](shop_contracts/lib/products/delete_product.dart) | The endpoint `DeleteProduct` and its incoming contract, with a required `If-Match` |
| [`lib/products/delete_product_handler.dart`](shop_service/lib/products/delete_product_handler.dart) | A `ResourceHandler` like `UpdateProduct`. `handleFound` calls `ProductStore.delete` and gives `204` |
| [`shop_contracts/lib/products/search_products.dart`](shop_contracts/lib/products/search_products.dart) | The endpoint `SearchProducts`, the query parameters and their rules, and the result `OutgoingProductList` |
| [`lib/products/search_products_handler.dart`](shop_service/lib/products/search_products_handler.dart) | An `ActionHandler`. `toProductSearch` checks the rules that use two parameters, then the store searches |
| [`shop_contracts/lib/products/list_products.dart`](shop_contracts/lib/products/list_products.dart) | The endpoint `ListProducts`, its paging (`ListSort`, `-updatedAt`, tie-breaker `id`) and its filters (`ProductFilter`) |
| [`lib/products/list_products_handler.dart`](shop_service/lib/products/list_products_handler.dart) | An `ActionHandler`: it calls `ProductStore.list` and gives `Reply.page`. The engine signs the cursors and writes `Link` |
| [`lib/products/product_list.dart`](shop_service/lib/products/product_list.dart) | The `PgSortColumn`s and `PgFilterColumn`s of the list, and `listInMemory` for the memory store |
| [`shop_contracts/lib/products/export_products.dart`](shop_contracts/lib/products/export_products.dart) | The endpoint `ExportProducts`, and the result `OutgoingProductExport` with the state and the version of each product |
| [`lib/products/export_products_handler.dart`](shop_service/lib/products/export_products_handler.dart) | An `ActionHandler` on a route with `WorkScope.none`. It reads the committed rows |
| [`shop_contracts/lib/products/incoming_patch_product.dart`](shop_contracts/lib/products/incoming_patch_product.dart) | The endpoint `PatchProduct` and its merge patch |
| [`lib/products/patch_product_handler.dart`](shop_service/lib/products/patch_product_handler.dart) | A `ResourceHandler`: `applyPatch` changes only the fields that the patch names |
| [`shop_contracts/lib/refunds/create_refund.dart`](shop_contracts/lib/refunds/create_refund.dart) | The endpoint `CreateRefund`, with the variants of its body: `full`, `lines` and `amount` |
| [`lib/refunds/refund_rules.dart`](shop_service/lib/refunds/refund_rules.dart) | The rules of a refund, in pure functions |
| [`lib/refunds/create_refund_handler.dart`](shop_service/lib/refunds/create_refund_handler.dart) | The handler of `CreateRefund`. The tokens `local-agent`, `local-supervisor` and `local-owner` can call it |
| [`lib/shop_issue_messages.dart`](shop_service/lib/shop_issue_messages.dart) | `ShopIssueMessages`: the messages of the domain kinds of the shop |
| [`lib/minimum_version_interceptor.dart`](shop_service/lib/minimum_version_interceptor.dart) | `MinimumVersionInterceptor`: a `400` with `ClientUpgradeRequired` for a client that is older than the minimum of the root |
| [`shop_contracts/lib/client_version.dart`](shop_contracts/lib/client_version.dart) | The domain kind `ClientUpgradeRequired`, so a client can read its code |

## Tests

From the repository root, run the tests of both packages:

```sh
cd examples/shop/shop_contracts && dart test
cd ../shop_service && dart test
```

| Test | What it shows |
|---|---|
| `shop_contracts/test/get_product_test.dart` | The contracts on their own: round trips, rules and the endpoint |
| `shop_service/test/products_test.dart` | `Money`, and the row rules of `InMemoryProductStore` |
| `shop_contracts/test/create_product_test.dart` | The CreateProduct contract: round trip, defaults, `SkuTaken` and the endpoint |
| `shop_service/test/create_product_test.dart` | CreateProduct through `MkApp`: `201`, `409`, every issue of the body, `expectIdempotent`, and what the handler gives the store |
| `shop_contracts/test/update_product_test.dart` | The UpdateProduct contract, and its required `If-Match` |
| `shop_service/test/update_product_test.dart` | UpdateProduct through `MkApp`: `200`, `428`, `412` from the engine and from the store, `404`, `410` and `422` |
| `shop_service/test/patch_product_test.dart` | PatchProduct through `MkApp`: a field that stays, a field that `null` clears, a partial price, and the media types |
| `shop_service/test/create_refund_handler_test.dart`, `refund_rules_test.dart` | CreateRefund through `MkApp`, and its rules alone |
| `shop_service/test/webhooks_test.dart` | `product.changed` goes to a subscription, signed, and the customer verifies it; a failing endpoint gets it again and is disabled after 5 days |
| `shop_contracts/test/delete_product_test.dart` | The DeleteProduct contract, and its required `If-Match` |
| `shop_service/test/delete_product_test.dart` | DeleteProduct through `MkApp`: `204`, `428`, `412` from the engine and from the store, `404`, `410` and `422` |
| `shop_contracts/test/search_products_test.dart` | The query string: defaults, types, wire names, every bad parameter at once, and `toRequest` |
| `shop_service/test/search_products_test.dart` | SearchProducts through `MkApp`: text, price, currency, sort, limit, include, and the rules of the handler |
| `shop_service/test/list_products_test.dart` | ListProducts through `MkApp`: `expectPagination` with inserts between the pages, the filters, and an operator that a filter does not allow |
| `shop_contracts/test/export_products_test.dart` | The ExportProducts endpoint, a round trip of the export, and a state that is not known |
| `shop_service/test/export_products_test.dart` | ExportProducts: each seed product with its state, no work for the request, and only committed rows |
| `shop_service/test/get_product_test.dart` | The endpoint through `MkApp`, with a scripted `MkProductStore`: `200`, `422`, `404`, `410`, `500` and `304` |
| `shop_service/test/get_product_handler_test.dart` | The endpoint with a `InMemoryProductStore` and a `FakeUnitOfWork` |
| `shop_service/test/memory_database_test.dart` | Transactions: commit, rollback, a snapshot at `begin`, a concurrent update, two SKUs, a closed work, read-only, a time limit, and each isolation level |
| `shop_service/test/in_memory_idempotency_store_test.dart` | The idempotency conformance suite, and the keys in transactions: locks, a replay after the commit, a rollback and a concurrent claim |
| `shop_service/test/build_shop_app_test.dart` | The app of `localRoot`: the routes, the seed, a commit, a replay and a concurrent key, a write in a read-only `GET`, two concurrent updates and a retry, and a rollback after a write |
| `shop_service/test/server_test.dart` | Starts `bin/server.dart` and sends real HTTP requests |
| `shop_service/test/contracts_test.dart` | Compares the public contracts with `test/contracts/v1.snapshot.json` |

`shopApp` in [`test/support/shop_app.dart`](shop_service/test/support/shop_app.dart) builds an `MkApp` with all routes and fakes. `MkApp` is strict: a test fails if the app gives a status or an issue that the endpoint does not document.

**Contract snapshots.** A change to a contract that is not breaking (for example, a new optional field or a new response) updates the snapshot when you run the tests. Commit the new snapshot with the change. A breaking change fails the test. If the break is on purpose, run the tests with `CADENCE_ACCEPT_BREAKING=1` and commit the new snapshot.

Before you commit, run all the checks of the repository from the root with [task](https://taskfile.dev/installation):

```sh
task check
```
