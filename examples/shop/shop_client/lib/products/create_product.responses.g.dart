// GENERATED CODE. Do not change this file. Run build_runner to write it again.

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:shop_contracts/products/create_product.dart';
import 'package:shop_contracts/products/outgoing_product.dart';

/// The typed result of `createProduct`: one class for each documented status.
sealed class CreateProductResponse {
  const CreateProductResponse({required this.meta});

  /// The metadata of the response.
  final ResponseMeta meta;
}

/// The status 201 of `createProduct`.
final class CreateProduct201 extends CreateProductResponse {
  /// Makes the result of the status 201.
  const CreateProduct201(this.body, {required this.etag, required this.location, required super.meta});

  /// The body of the response.
  final OutgoingProduct body;

  /// The value of the `etag` header.
  final String etag;

  /// The value of the `location` header.
  final Uri location;
}

/// A status of 400 or more of `createProduct`, with the issues of the problem.
final class CreateProductProblem extends CreateProductResponse {
  /// Makes the result from the [problem] response.
  CreateProductProblem(this.problem) : super(meta: problem.meta);

  /// The problem response.
  final ProblemResponse problem;

  /// Each issue of the problem, as a class for its kind.
  List<CreateProductIssue> get issues => [for (final issue in problem.issues) CreateProductIssue.of(issue)];
}

/// An issue of a problem of `createProduct`: one class for each kind that the endpoint declares.
sealed class CreateProductIssue {
  const CreateProductIssue(this.issue);

  /// Gives the class for the kind of the [issue].
  factory CreateProductIssue.of(Issue issue) => switch (issue.kind) {
    final SkuTaken kind => CreateProductSkuTaken(kind, issue),
    final UnknownSupplier kind => CreateProductUnknownSupplier(kind, issue),
    final SupplierInactive kind => CreateProductSupplierInactive(kind, issue),
    final PublishRequiresImage kind => CreateProductPublishRequiresImage(kind, issue),
    final Forbidden kind => CreateProductForbidden(kind, issue),
    _ => CreateProductOtherIssue(issue),
  };

  /// The issue, with its pointer and its severity.
  final Issue issue;
}

/// The issue `shop.sku_taken`.
final class CreateProductSkuTaken extends CreateProductIssue {
  /// Makes the class for the [kind] of the [issue].
  const CreateProductSkuTaken(this.kind, super.issue);

  /// The kind, with its typed values.
  final SkuTaken kind;
}

/// The issue `shop.unknown_supplier`.
final class CreateProductUnknownSupplier extends CreateProductIssue {
  /// Makes the class for the [kind] of the [issue].
  const CreateProductUnknownSupplier(this.kind, super.issue);

  /// The kind, with its typed values.
  final UnknownSupplier kind;
}

/// The issue `shop.supplier_inactive`.
final class CreateProductSupplierInactive extends CreateProductIssue {
  /// Makes the class for the [kind] of the [issue].
  const CreateProductSupplierInactive(this.kind, super.issue);

  /// The kind, with its typed values.
  final SupplierInactive kind;
}

/// The issue `shop.publish_requires_image`.
final class CreateProductPublishRequiresImage extends CreateProductIssue {
  /// Makes the class for the [kind] of the [issue].
  const CreateProductPublishRequiresImage(this.kind, super.issue);

  /// The kind, with its typed values.
  final PublishRequiresImage kind;
}

/// The issue `cadence.forbidden`.
final class CreateProductForbidden extends CreateProductIssue {
  /// Makes the class for the [kind] of the [issue].
  const CreateProductForbidden(this.kind, super.issue);

  /// The kind, with its typed values.
  final Forbidden kind;
}

/// An issue with a different kind, for example an incorrect field or a code that the client does not know.
final class CreateProductOtherIssue extends CreateProductIssue {
  /// Makes the class for the [issue].
  const CreateProductOtherIssue(super.issue);
}

/// The typed call of `createProduct`. Each documented status gives a value of [CreateProductResponse].
final TypedEndpoint<IncomingCreateProduct, CreateProductResponse> createProductTyped = createProduct
    .typed<CreateProductResponse>(
      on: {
        201: (body, meta) {
          final etag = meta.etag;
          final location = meta.location;
          if (etag == null || location == null) return null;
          return CreateProduct201(body as OutgoingProduct, etag: etag, location: location, meta: meta);
        },
      },
      problem: CreateProductProblem.new,
    );
