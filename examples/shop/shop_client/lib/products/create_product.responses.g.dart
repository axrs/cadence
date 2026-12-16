// GENERATED CODE. Do not change this file. Run build_runner to write it again.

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
