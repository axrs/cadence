/// The webhooks of the shop: each changed product goes to the subscriptions of `product.changed`.
///
/// A root with [ShopWebhooks] sends the event. A root without it does not: the shop then needs no job store.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_webhooks/cadence_webhooks.dart';

import 'products/product.dart';
import 'shop_deps.dart';
import 'shop_effects.dart';

/// The data of the webhook event `product.changed`.
final class ProductChanged {
  /// Makes the event of the product [productId].
  const ProductChanged({required this.productId, required this.name, required this.status, required this.version});

  /// Makes the event of the changed [product].
  ProductChanged.of(Product product)
    : this(productId: product.id.value, name: product.name, status: product.status.name, version: product.version);

  /// The id of the product.
  final String productId;

  /// The name of the product after the change.
  final String name;

  /// The status of the product after the change: `draft`, `published` or `discontinued`.
  final String status;

  /// The version of the product after the change.
  final int version;

  /// The contract of the data. The AsyncAPI document of the shop shows its schema.
  static const contract = Contract<ProductChanged>(name: 'ProductChanged', schema: ObjectRule(_read), toData: _toData);

  static Checked<ProductChanged> _read(ObjectReader f) {
    final id = f.required('productId', const TextRule(minLength: 1, maxLength: 64));
    final name = f.required('name', const TextRule(minLength: 1, maxLength: 200));
    final status = f.required('status', const TextRule(minLength: 1, maxLength: 20));
    final version = f.required('version', const Integer(min: 0));
    return f.build(
      () => ProductChanged(productId: id.value, name: name.value, status: status.value, version: version.value),
    );
  }

  static Object? _toData(ProductChanged e) => {
    'productId': e.productId,
    'name': e.name,
    'status': e.status,
    'version': e.version,
  };
}

/// The event `product.changed`, with the contract of its data.
const productChanged = WebhookEvent<ProductChanged>('product.changed', ProductChanged.contract);

/// The parts of the webhooks of the shop: the job store, the stores of the webhooks, and the outgoing webhooks.
final class ShopWebhooks {
  /// Makes the webhooks with the [jobs] store, the [subscriptions] and the log of the [deliveries].
  ///
  /// Give [post] and [resolve] in a test. Give [allowPrivateAddresses] only for a subscription on this machine.
  ShopWebhooks({
    required this.jobs,
    required this.subscriptions,
    required this.deliveries,
    WebhookPost? post,
    ResolveHost? resolve,
    bool allowPrivateAddresses = false,
  }) : outgoing = OutgoingWebhooks<ShopDeps>(
         subscriptions: (_) => subscriptions,
         deliveries: (_) => deliveries,
         post: post,
         resolve: resolve,
         allowPrivateAddresses: allowPrivateAddresses,
         events: const [productChanged],
       );

  /// The store of the jobs of the webhooks: the fan-out job and the delivery job.
  final JobStore jobs;

  /// The subscriptions. A test uses `InMemoryWebhookStore`; a shop on Postgres uses `PgWebhookStore`.
  final SubscriptionStore subscriptions;

  /// The log of the attempts. One store can give both: `InMemoryWebhookStore` and `PgWebhookStore` do.
  final DeliveryStore deliveries;

  /// The outgoing webhooks, with the event [productChanged].
  final OutgoingWebhooks<ShopDeps> outgoing;

  /// The jobs of the shop: the two jobs of the webhooks.
  JobRegistry<ShopDeps> get jobRegistry => JobRegistry(webhookJobs(outgoing));

  /// The effects of the shop: [shopEffects], and the outbox route of [productChanged].
  EffectRegistry<ShopDeps> get effects =>
      EffectRegistry([...shopEffects.routes, ...webhookRoutes(outgoing, store: (_) => jobs)]);
}

/// Records the event `product.changed` for the [product], if the shop has [webhooks].
void recordProductChanged(RequestContext ctx, Product product, ShopWebhooks? webhooks) {
  if (webhooks != null) ctx.effects.record(ProductChanged.of(product));
}
