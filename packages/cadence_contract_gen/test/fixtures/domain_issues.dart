// Issue kinds with `@IssueCode`. The file `domain_issues.g.dart` is the output of build_runner. Run
// `dart run build_runner build` in this package to write it again.
import 'package:cadence_contract/cadence_contract.dart';

part 'domain_issues.g.dart';

/// The SKU is already used by another product.
@IssueCode('shop.sku_taken', status: 409)
final class SkuTaken extends DomainIssue with _$SkuTakenIssue {
  /// Makes the kind.
  const SkuTaken(this.sku);

  /// The SKU that is already used.
  final String sku;

  /// The description of the kind.
  static const info = _$SkuTakenInfo;
}

/// The stock is too low for the order.
@IssueCode('shop.stock_too_low', status: 422)
final class StockTooLow extends DomainIssue with _$StockTooLowIssue {
  /// Makes the kind.
  const StockTooLow({required this.available, required this.skus, this.warehouse});

  /// The number of items in stock.
  final int available;

  /// The SKUs with too little stock.
  final List<String> skus;

  /// The warehouse, if the order names one.
  final String? warehouse;

  /// The description of the kind.
  static const info = _$StockTooLowInfo;
}

/// The catalog is frozen. The kind has no params.
@IssueCode('shop.catalog_frozen', status: 423)
final class CatalogFrozen extends DomainIssue with _$CatalogFrozenIssue {
  /// Makes the kind.
  const CatalogFrozen();

  /// The description of the kind.
  static const info = _$CatalogFrozenInfo;
}
