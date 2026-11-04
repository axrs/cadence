// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

part of 'domain_issues.dart';

/// The description of the issue kind [SkuTaken]: its code, its status and its `fromParams`.
const _$SkuTakenInfo = IssueInfo<SkuTaken>('shop.sku_taken', status: 409, fromParams: _$SkuTakenFromParams);

/// Makes a [SkuTaken] from the params of a problem. If a param is missing or not correct, gives a `Fail`.
///
/// A param that the kind does not know is not an issue, because a later version of the server can add params.
Checked<SkuTaken> _$SkuTakenFromParams(Map<String, Object?> params) =>
    const ObjectRule(_$SkuTakenRead, strict: false).parse(params);

Checked<SkuTaken> _$SkuTakenRead(ObjectReader f) {
  final sku = f.required('sku', const Described(TextRule(), 'The SKU that is already used.'));
  return f.build(() => SkuTaken(sku.value));
}

/// The members of the issue kind [SkuTaken]: `descriptor` and `params`. Only [SkuTaken] mixes in this mixin.
base mixin _$SkuTakenIssue on DomainIssue {
  @override
  IssueInfo<SkuTaken> get descriptor => _$SkuTakenInfo;

  @override
  Map<String, Object?> get params {
    final value = this as SkuTaken;
    return {
      'sku': value.sku,
    };
  }
}

/// The description of the issue kind [StockTooLow]: its code, its status and its `fromParams`.
const _$StockTooLowInfo = IssueInfo<StockTooLow>(
  'shop.stock_too_low',
  status: 422,
  fromParams: _$StockTooLowFromParams,
);

/// Makes a [StockTooLow] from the params of a problem. If a param is missing or not correct, gives a `Fail`.
///
/// A param that the kind does not know is not an issue, because a later version of the server can add params.
Checked<StockTooLow> _$StockTooLowFromParams(Map<String, Object?> params) =>
    const ObjectRule(_$StockTooLowRead, strict: false).parse(params);

Checked<StockTooLow> _$StockTooLowRead(ObjectReader f) {
  final available = f.required('available', const Described(Integer(), 'The number of items in stock.'));
  final skus = f.required('skus', const Described(Many(TextRule()), 'The SKUs with too little stock.'));
  final warehouse = f.optional('warehouse', const Described(TextRule(), 'The warehouse, if the order names one.'));
  return f.build(() => StockTooLow(available: available.value, skus: skus.value, warehouse: warehouse.value));
}

/// The members of the issue kind [StockTooLow]: `descriptor` and `params`. Only [StockTooLow] mixes in this mixin.
base mixin _$StockTooLowIssue on DomainIssue {
  @override
  IssueInfo<StockTooLow> get descriptor => _$StockTooLowInfo;

  @override
  Map<String, Object?> get params {
    final value = this as StockTooLow;
    return {
      'available': value.available,
      'skus': value.skus,
      'warehouse': ?value.warehouse,
    };
  }
}

/// The description of the issue kind [CatalogFrozen]: its code, its status and its `fromParams`.
const _$CatalogFrozenInfo = IssueInfo<CatalogFrozen>(
  'shop.catalog_frozen',
  status: 423,
  fromParams: _$CatalogFrozenFromParams,
);

/// Makes a [CatalogFrozen] from the params of a problem. If a param is missing or not correct, gives a `Fail`.
///
/// A param that the kind does not know is not an issue, because a later version of the server can add params.
Checked<CatalogFrozen> _$CatalogFrozenFromParams(Map<String, Object?> params) =>
    const ObjectRule(_$CatalogFrozenRead, strict: false).parse(params);

Checked<CatalogFrozen> _$CatalogFrozenRead(ObjectReader f) {
  return f.build(() => const CatalogFrozen());
}

/// The members of the issue kind [CatalogFrozen]: `descriptor` and `params`. Only [CatalogFrozen] mixes in this mixin.
base mixin _$CatalogFrozenIssue on DomainIssue {
  @override
  IssueInfo<CatalogFrozen> get descriptor => _$CatalogFrozenInfo;

  @override
  Map<String, Object?> get params => const {};
}
