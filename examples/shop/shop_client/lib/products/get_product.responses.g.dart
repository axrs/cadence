// GENERATED CODE. Do not change this file. Run build_runner to write it again.

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:shop_contracts/products/get_product.dart';
import 'package:shop_contracts/products/outgoing_product.dart';

/// The typed result of `getProduct`: one class for each documented status.
sealed class GetProductResponse {
  const GetProductResponse({required this.meta});

  /// The metadata of the response.
  final ResponseMeta meta;
}

/// The status 200 of `getProduct`.
final class GetProduct200 extends GetProductResponse {
  /// Makes the result of the status 200.
  const GetProduct200(this.body, {required super.meta});

  /// The body of the response.
  final OutgoingProduct body;
}

/// The status 304 of `getProduct`.
final class GetProduct304 extends GetProductResponse {
  /// Makes the result of the status 304.
  const GetProduct304({required super.meta});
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
    final Gone kind => GetProductGone(kind, issue),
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

/// The issue `cadence.gone`.
final class GetProductGone extends GetProductIssue {
  /// Makes the class for the [kind] of the [issue].
  const GetProductGone(this.kind, super.issue);

  /// The kind, with its typed values.
  final Gone kind;
}

/// An issue with a different kind, for example an incorrect field or a code that the client does not know.
final class GetProductOtherIssue extends GetProductIssue {
  /// Makes the class for the [issue].
  const GetProductOtherIssue(super.issue);
}

/// The typed call of `getProduct`. Each documented status gives a value of [GetProductResponse].
final TypedEndpoint<IncomingGetProduct, GetProductResponse> getProductTyped = getProduct.typed<GetProductResponse>(
  on: {
    200: (body, meta) => GetProduct200(body as OutgoingProduct, meta: meta),
    304: (body, meta) => GetProduct304(meta: meta),
  },
  problem: GetProductProblem.new,
);
