/// The samples of the README of `cadence_aws`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_uploads/cadence_uploads.dart';

import '../guides/rate_limits.dart' show appLimits;
import '../guides/uploads.dart' show purposes;

/// The root of the shop: the clients for the life of the process.
final class ShopRoot {
  /// Makes the root with the [dynamo] and [s3] clients.
  const ShopRoot(this.dynamo, this.s3);

  /// The client of DynamoDB.
  final DynamoDbClient dynamo;

  /// The client of S3.
  final S3Client s3;
}

/// The dependencies of one request of the shop.
final class ShopDeps {
  /// Makes the dependencies of a request. The stores add their writes to the [batch].
  ShopDeps.bound(this.root, TransactWrite this.batch, Work<ShopDeps> this.work, {this.idempotency});

  /// Makes the dependencies of a job or a startup check, with no work.
  ShopDeps.unbound(this.root) : batch = null, work = null, idempotency = null;

  /// The root of the process.
  final ShopRoot root;

  /// The writes of the request, or `null` with no work.
  final TransactWrite? batch;

  /// The work of the request, or `null` with no work.
  final Work<ShopDeps>? work;

  /// The idempotency keys, or `null` if the app does not use them.
  final IdempotencyStore? idempotency;

  /// The upload store of the shop.
  UploadStore get uploads => S3UploadStore(client: root.s3, bucket: 'shop-uploads', prefix: 'shop/');
}

/// Signs a request to DynamoDB and presigns a URL of S3.
({Map<String, String> headers, Uri url}) signatures(
  AwsCredentials credentials,
  Uri endpoint,
  Uri objectUrl,
  List<int> body,
) {
  // #docregion signatures
  final signer = SigV4(credentials, region: 'eu-west-1', service: 'dynamodb');
  final headers = signer.signHeaders(
    method: 'POST',
    url: endpoint,
    at: DateTime.now(),
    headers: {'x-amz-target': 'DynamoDB_20120810.GetItem'},
    body: body,
  );

  final s3 = SigV4(credentials, region: 'eu-west-1', service: 's3');
  final url = s3.presign(method: 'PUT', url: objectUrl, at: DateTime.now(), expires: const Duration(minutes: 15));
  // #enddocregion signatures
  return (headers: headers, url: url);
}

/// Makes the unit of work of DynamoDB.
UnitOfWork<ShopRoot, ShopDeps> unitOfWork() {
  // #docregion work
  final work = BatchedUnitOfWork<ShopRoot, ShopDeps>(
    client: (root) => root.dynamo, // one DynamoDbClient in the root
    bind: (root, batch, work) => ShopDeps.bound(root, batch, work),
    unbound: ShopDeps.unbound,
  );
  // #enddocregion work
  return work;
}

/// The unit of work of DynamoDB, with the idempotency keys in the same transaction.
final idempotentWork = BatchedUnitOfWork<ShopRoot, ShopDeps>(
  client: (root) => root.dynamo,
  // #docregion idempotency
  bind: (root, batch, work) => ShopDeps.bound(
    root,
    batch,
    work,
    idempotency: DynamoIdempotencyStore(client: root.dynamo, batch: batch, table: 'cadence_idempotency'),
  ),
  // #enddocregion idempotency
);

/// Makes the outbox store of a request, and the outbox store of the relay.
({OutboxStore request, OutboxStore relay}) outboxStores(ShopRoot root, TransactWrite batch) {
  // #docregion outbox
  // In a request: the entries go in the batch, and commit with the data.
  final requestStore = DynamoOutboxStore(client: root.dynamo, table: 'cadence_outbox', batch: batch);

  // In the relay: no batch.
  final relayStore = DynamoOutboxStore(client: root.dynamo, table: 'cadence_outbox');
  // #enddocregion outbox
  return (request: requestStore, relay: relayStore);
}

/// Builds the app with the rate limits in DynamoDB.
Checked<App<ShopRoot, ShopDeps>> rateLimitedApp(ShopRoot root, List<Route<Object?, ShopDeps>> routes) {
  // #docregion rate-limits
  // In the root, one store for the process:
  final rateLimitStore = DynamoRateLimitStore(client: root.dynamo, table: 'cadence_rate_limits');

  final app = App.build(
    routes: routes,
    root: root,
    work: unitOfWork(),
    rateLimits: RateLimits(store: rateLimitStore, defaults: appLimits),
  );
  // #enddocregion rate-limits
  return app;
}

/// A product of the shop.
final class Product {
  /// Makes the product.
  const Product(this.id, this.name);

  /// The id of the product.
  final String id;

  /// The name of the product.
  final String name;
}

/// The sorts of a list of products.
enum ProductSort {
  /// The time that the product was made.
  createdAt,
}

/// Makes a product from an item of DynamoDB.
Product productOf(Object? item) => switch (item) {
  {'pk': {'S': final String id}, 'name': {'S': final String name}} => Product(id, name),
  _ => const Product('', ''),
};

/// Gives a page of the products of the table in DynamoDB.
Future<Checked<Page<Product>>> productPage(DynamoDbClient dynamo, PageRequest<ProductSort> page) =>
    _ProductTable(dynamo).listProducts(page);

final class _ProductTable {
  _ProductTable(this.dynamo);

  final DynamoDbClient dynamo;

  // #docregion paging
  // Each step gives a `Checked`: a bad cursor or a failed call gives its `Fail`, and the next step does not run.
  Future<Checked<Page<Product>>> listProducts(PageRequest<ProductSort> page) =>
      DynamoPage.of(
        page,
        sorts: {
          ProductSort.createdAt: const DynamoSort(index: 'byCreatedAt', keys: ['pk', 'sk', 'createdAt']),
        },
        defaultSort: const DynamoSort(keys: ['pk', 'sk']),
      ).flatMap(
        (paging) => dynamo
            .call('Query', paging.query({'TableName': 'products', 'KeyConditionExpression': 'pk = :shop'}))
            .map(
              // The items made from `Items`, in the same order.
              (output) => paging.page(output, [
                for (final item in output['Items'] as List<Object?>? ?? const []) productOf(item),
              ]),
            ),
      );
  // #enddocregion paging
}

/// Makes the upload store on S3, and the ticket flow.
({UploadStore store, Uploads<ShopDeps> uploads}) s3Uploads() {
  // #docregion uploads
  final s3 = S3Client.fromEnvironment().valueOrNull!; // one client in the root
  final store = S3UploadStore(client: s3, bucket: 'shop-uploads', prefix: 'shop/');
  final uploads = Uploads<ShopDeps>(store: (deps) => deps.uploads, purposes: purposes);
  // #enddocregion uploads
  return (store: store, uploads: uploads);
}
