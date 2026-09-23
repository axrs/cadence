# Example: shop

An example service that uses cadence. It shows the layout of a cadence app:

- `shop_contracts`: the public contracts. Server code and client code can use this package.
- `shop_service`: the internal models, the stores, the handlers and the transformers. Only the server uses this package.

`shop_contracts` must not import `shop_service`. The import check (`dart run tool/check_imports.dart`) makes sure of this.

Status: **pre-release**. `shop_contracts` has the contracts of `GetProduct`. `shop_service` has the product model, an in-memory store, the transformer, the `GetProduct` handler, `buildShopApp` and `localRoot`. It has no server yet.
