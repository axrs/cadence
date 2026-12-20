// GENERATED CODE. Do not change this file. Run build_runner to write it again.

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_treble/cadence_treble.dart';

import 'client_endpoints.dart';
import 'domain_issues.dart';

/// The typed result of `getProduct`: one class for each documented status.
sealed class GetProductResponse {
  const GetProductResponse({required this.meta});

  /// The metadata of the response.
  final ResponseMeta meta;
}

/// The status 200 of `getProduct`.
final class GetProduct200 extends GetProductResponse {
  /// Makes the result of the status 200.
  const GetProduct200(this.body, {required this.etag, required super.meta});

  /// The body of the response.
  final OutgoingProduct body;

  /// The value of the `etag` header.
  final String etag;
}

/// The status 304 of `getProduct`.
final class ProductNotModified extends GetProductResponse {
  /// Makes the result of the status 304.
  const ProductNotModified({required super.meta});
}

/// A status of 400 or more of `getProduct`, with the issues of the problem.
final class GetProductProblem extends GetProductResponse {
  /// Makes the result from the [problem] response.
  GetProductProblem(this.problem) : super(meta: problem.meta);

  /// The problem response.
  final ProblemResponse problem;

  /// Each issue of the problem, as a class for its kind.
  List<GetProductIssue> get issues => [for (final issue in problem.issues) GetProductIssue.of(issue)];
}

/// An issue of a problem of `getProduct`: one class for each kind that the endpoint declares.
sealed class GetProductIssue {
  const GetProductIssue(this.issue);

  /// Gives the class for the kind of the [issue].
  factory GetProductIssue.of(Issue issue) => switch (issue.kind) {
    final NotFound kind => GetProductNotFound(kind, issue),
    _ => GetProductOtherIssue(issue),
  };

  /// The issue, with its pointer and its severity.
  final Issue issue;
}

/// The issue `cadence.not_found`.
final class GetProductNotFound extends GetProductIssue {
  /// Makes the class for the [kind] of the [issue].
  const GetProductNotFound(this.kind, super.issue);

  /// The kind, with its typed values.
  final NotFound kind;
}

/// An issue with a different kind, for example an incorrect field or a code that the client does not know.
final class GetProductOtherIssue extends GetProductIssue {
  /// Makes the class for the [issue].
  const GetProductOtherIssue(super.issue);
}

/// The typed call of `getProduct`. Each documented status gives a value of [GetProductResponse].
final TypedEndpoint<IncomingProductId, GetProductResponse> getProductTyped = getProduct.typed<GetProductResponse>(
  on: {
    200: (body, meta) {
      final etag = meta.etag;
      if (etag == null) return null;
      return GetProduct200(body as OutgoingProduct, etag: etag, meta: meta);
    },
    304: (body, meta) => ProductNotModified(meta: meta),
  },
  problem: GetProductProblem.new,
);

/// The typed result of `copyProduct`: one class for each documented status.
sealed class CopyProductResponse {
  const CopyProductResponse({required this.meta});

  /// The metadata of the response.
  final ResponseMeta meta;
}

/// The status 201 of `copyProduct`.
final class ProductCopied extends CopyProductResponse {
  /// Makes the result of the status 201.
  const ProductCopied(this.body, {required this.location, required this.xCopyCount, required super.meta});

  /// The body of the response.
  final OutgoingProduct body;

  /// The value of the `location` header.
  final Uri location;

  /// The value of the `x-copy-count` header.
  final String xCopyCount;
}

/// The status 202 of `copyProduct`.
final class CopyPending extends CopyProductResponse {
  /// Makes the result of the status 202.
  const CopyPending({required super.meta});
}

/// A status of 400 or more of `copyProduct`, with the issues of the problem.
final class CopyProductProblem extends CopyProductResponse {
  /// Makes the result from the [problem] response.
  CopyProductProblem(this.problem) : super(meta: problem.meta);

  /// The problem response.
  final ProblemResponse problem;
}

/// The typed call of `copyProduct`. Each documented status gives a value of [CopyProductResponse].
final TypedEndpoint<IncomingProductId, CopyProductResponse> copyProductTyped = copyProduct.typed<CopyProductResponse>(
  on: {
    201: (body, meta) {
      final location = meta.location;
      final xCopyCount = meta.headers.first('x-copy-count');
      if (location == null || xCopyCount == null) return null;
      return ProductCopied(body as OutgoingProduct, location: location, xCopyCount: xCopyCount, meta: meta);
    },
    202: (body, meta) => CopyPending(meta: meta),
  },
  problem: CopyProductProblem.new,
);

/// The typed result of `renameProduct`: one class for each documented status.
sealed class RenameProductResponse {
  const RenameProductResponse({required this.meta});

  /// The metadata of the response.
  final ResponseMeta meta;
}

/// The status 204 of `renameProduct`.
final class RenameProduct204 extends RenameProductResponse {
  /// Makes the result of the status 204.
  const RenameProduct204({required super.meta});
}

/// A status of 400 or more of `renameProduct`, with the issues of the problem.
final class RenameProductProblem extends RenameProductResponse {
  /// Makes the result from the [problem] response.
  RenameProductProblem(this.problem) : super(meta: problem.meta);

  /// The problem response.
  final ProblemResponse problem;

  /// Each issue of the problem, as a class for its kind.
  List<RenameProductIssue> get issues => [for (final issue in problem.issues) RenameProductIssue.of(issue)];
}

/// An issue of a problem of `renameProduct`: one class for each kind that the endpoint declares.
sealed class RenameProductIssue {
  const RenameProductIssue(this.issue);

  /// Gives the class for the kind of the [issue].
  factory RenameProductIssue.of(Issue issue) => switch (issue.kind) {
    final SkuTaken kind => RenameProductSkuTaken(kind, issue),
    final StockTooLow kind => RenameProductStockTooLow(kind, issue),
    final NotFound kind => RenameProductNotFound(kind, issue),
    final CatalogFrozen kind => RenameProductCatalogFrozen(kind, issue),
    _ => RenameProductOtherIssue(issue),
  };

  /// The issue, with its pointer and its severity.
  final Issue issue;
}

/// The issue `shop.sku_taken`.
final class RenameProductSkuTaken extends RenameProductIssue {
  /// Makes the class for the [kind] of the [issue].
  const RenameProductSkuTaken(this.kind, super.issue);

  /// The kind, with its typed values.
  final SkuTaken kind;
}

/// The issue `shop.stock_too_low`.
final class RenameProductStockTooLow extends RenameProductIssue {
  /// Makes the class for the [kind] of the [issue].
  const RenameProductStockTooLow(this.kind, super.issue);

  /// The kind, with its typed values.
  final StockTooLow kind;
}

/// The issue `cadence.not_found`.
final class RenameProductNotFound extends RenameProductIssue {
  /// Makes the class for the [kind] of the [issue].
  const RenameProductNotFound(this.kind, super.issue);

  /// The kind, with its typed values.
  final NotFound kind;
}

/// The issue `shop.catalog_frozen`.
final class RenameProductCatalogFrozen extends RenameProductIssue {
  /// Makes the class for the [kind] of the [issue].
  const RenameProductCatalogFrozen(this.kind, super.issue);

  /// The kind, with its typed values.
  final CatalogFrozen kind;
}

/// An issue with a different kind, for example an incorrect field or a code that the client does not know.
final class RenameProductOtherIssue extends RenameProductIssue {
  /// Makes the class for the [issue].
  const RenameProductOtherIssue(super.issue);
}

/// The typed call of `renameProduct`. Each documented status gives a value of [RenameProductResponse].
final TypedEndpoint<IncomingProductId, RenameProductResponse> renameProductTyped = renameProduct
    .typed<RenameProductResponse>(
      on: {
        204: (body, meta) => RenameProduct204(meta: meta),
      },
      problem: RenameProductProblem.new,
    );
