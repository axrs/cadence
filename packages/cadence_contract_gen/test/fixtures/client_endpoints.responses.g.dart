// GENERATED CODE. Do not change this file. Run build_runner to write it again.

import 'package:cadence_treble/cadence_treble.dart';

import 'client_endpoints.dart';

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
