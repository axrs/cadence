// GENERATED CODE. Do not change this file. Run build_runner to write it again.
// A class that does not use its members mixin leaves the mixin unused.
// ignore_for_file: unused_element

part of 'create_product.dart';

/// The description of the issue kind [SkuTaken]: its code, its status and its `fromParams`.
const _$SkuTakenInfo = IssueInfo<SkuTaken>('shop.sku_taken', status: 409, fromParams: _$SkuTakenFromParams);

/// Makes a [SkuTaken] from the params of a problem. If a param is missing or not correct, gives a `Fail`.
///
/// A param that the kind does not know is not an issue, because a later version of the server can add params.
Checked<SkuTaken> _$SkuTakenFromParams(Map<String, Object?> params) =>
    const ObjectRule(_$SkuTakenRead, strict: false).parse(params);

Checked<SkuTaken> _$SkuTakenRead(ObjectReader f) {
  final sku = f.required('sku', const Described(TextRule(), 'The SKU that is not free.'));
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

/// The description of the issue kind [UnknownSupplier]: its code, its status and its `fromParams`.
const _$UnknownSupplierInfo = IssueInfo<UnknownSupplier>(
  'shop.unknown_supplier',
  status: 400,
  fromParams: _$UnknownSupplierFromParams,
);

/// Makes a [UnknownSupplier] from the params of a problem. If a param is missing or not correct, gives a `Fail`.
///
/// A param that the kind does not know is not an issue, because a later version of the server can add params.
Checked<UnknownSupplier> _$UnknownSupplierFromParams(Map<String, Object?> params) =>
    const ObjectRule(_$UnknownSupplierRead, strict: false).parse(params);

Checked<UnknownSupplier> _$UnknownSupplierRead(ObjectReader f) {
  final supplierId = f.required('supplierId', const Described(TextRule(), 'The id that the request gave.'));
  return f.build(() => UnknownSupplier(supplierId.value));
}

/// The members of the issue kind [UnknownSupplier]: `descriptor` and `params`. Only [UnknownSupplier] mixes in this mixin.
base mixin _$UnknownSupplierIssue on DomainIssue {
  @override
  IssueInfo<UnknownSupplier> get descriptor => _$UnknownSupplierInfo;

  @override
  Map<String, Object?> get params {
    final value = this as UnknownSupplier;
    return {
      'supplierId': value.supplierId,
    };
  }
}

/// The description of the issue kind [SupplierInactive]: its code, its status and its `fromParams`.
const _$SupplierInactiveInfo = IssueInfo<SupplierInactive>(
  'shop.supplier_inactive',
  status: 409,
  fromParams: _$SupplierInactiveFromParams,
);

/// Makes a [SupplierInactive] from the params of a problem. If a param is missing or not correct, gives a `Fail`.
///
/// A param that the kind does not know is not an issue, because a later version of the server can add params.
Checked<SupplierInactive> _$SupplierInactiveFromParams(Map<String, Object?> params) =>
    const ObjectRule(_$SupplierInactiveRead, strict: false).parse(params);

Checked<SupplierInactive> _$SupplierInactiveRead(ObjectReader f) {
  final supplierId = f.required(
    'supplierId',
    const Described(TextRule(), 'The id of the supplier that is not active.'),
  );
  return f.build(() => SupplierInactive(supplierId.value));
}

/// The members of the issue kind [SupplierInactive]: `descriptor` and `params`. Only [SupplierInactive] mixes in this mixin.
base mixin _$SupplierInactiveIssue on DomainIssue {
  @override
  IssueInfo<SupplierInactive> get descriptor => _$SupplierInactiveInfo;

  @override
  Map<String, Object?> get params {
    final value = this as SupplierInactive;
    return {
      'supplierId': value.supplierId,
    };
  }
}

/// The description of the issue kind [PublishRequiresImage]: its code, its status and its `fromParams`.
const _$PublishRequiresImageInfo = IssueInfo<PublishRequiresImage>(
  'shop.publish_requires_image',
  status: 400,
  fromParams: _$PublishRequiresImageFromParams,
);

/// Makes a [PublishRequiresImage] from the params of a problem. If a param is missing or not correct, gives a `Fail`.
///
/// A param that the kind does not know is not an issue, because a later version of the server can add params.
Checked<PublishRequiresImage> _$PublishRequiresImageFromParams(Map<String, Object?> params) =>
    const ObjectRule(_$PublishRequiresImageRead, strict: false).parse(params);

Checked<PublishRequiresImage> _$PublishRequiresImageRead(ObjectReader f) {
  return f.build(() => const PublishRequiresImage());
}

/// The members of the issue kind [PublishRequiresImage]: `descriptor` and `params`. Only [PublishRequiresImage] mixes in this mixin.
base mixin _$PublishRequiresImageIssue on DomainIssue {
  @override
  IssueInfo<PublishRequiresImage> get descriptor => _$PublishRequiresImageInfo;

  @override
  Map<String, Object?> get params => const {};
}
