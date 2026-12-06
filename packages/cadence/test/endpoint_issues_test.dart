import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

Checked<Object?> readNothing(RequestReader r) => r.build(() => null);

Endpoint<Object?> endpoint({
  BodyRule body = .none,
  Authentication authentication = .none,
  Access access = .none,
  Preconditions preconditions = .none,
  Idempotency idempotency = .none,
  Set<String>? consumes,
}) => Endpoint<Object?>(
  name: 'Example',
  method: HttpMethod.post,
  path: '/examples',
  incoming: RequestContract<Object?>(name: 'IncomingExample', read: readNothing, body: body),
  authentication: authentication,
  access: access,
  preconditions: preconditions,
  idempotency: idempotency,
  consumes: consumes,
  responses: const {},
);

/// The codes of the implied issues of [declared], minus the issues that each endpoint has.
Set<String> extra(Endpoint<Object?> declared) => {
  for (final info in declared.impliedIssues.difference(endpoint().impliedIssues)) info.code,
};

/// A domain kind of the shop for the tests, with the [info].
final class ShopKind extends DomainIssue {
  const ShopKind(this.info);
  final IssueInfo<ShopKind> info;

  @override
  // The interface names the getter.
  // ignore: match-getter-setter-field-names
  IssueInfo<ShopKind> get descriptor => info;

  @override
  Map<String, Object?> get params => const {};
}

const skuTaken = IssueInfo<ShopKind>('shop.sku_taken', status: 409);
const unknownSupplier = IssueInfo<ShopKind>('shop.unknown_supplier', status: 400);
const supplierInactive = IssueInfo<ShopKind>('shop.supplier_inactive', status: 409);
const publishRequiresImage = IssueInfo<ShopKind>('shop.publish_requires_image', status: 400);

/// CreateProduct as the shop declares it, with no contract for the response.
const createProduct = Endpoint<Object?>(
  name: 'CreateProduct',
  method: HttpMethod.post,
  path: '/products',
  incoming: RequestContract<Object?>(name: 'IncomingCreateProduct', read: readNothing, body: .required),
  authentication: .required,
  access: Access(scopes: {'products:write'}, permissions: {'products.create', 'products.publish'}),
  idempotency: Idempotency.optional(),
  responses: {201: ResponseSpec.empty()},
  issues: {unknownSupplier, publishRequiresImage, Forbidden.info, skuTaken, supplierInactive},
);

Map<int, Set<String>> codesByStatus(Endpoint<Object?> declared) => {
  for (final MapEntry(key: status, value: infos) in declared.documentedIssues.entries)
    status: {for (final info in infos) info.code},
};

void main() {
  test('a missing field is 422, and too many issues is 400', () {
    expect(Required.info.status, 422);
    expect(TooManyIssues.info.status, 400);
  });

  test('each endpoint has the validation kinds', () {
    expect(
      endpoint().impliedIssues,
      containsAll(<IssueInfo>[Required.info, TypeMismatch.info, UnknownField.info, TooManyIssues.info]),
    );
  });

  test('each endpoint has 406, 500, 503 and 504', () {
    expect(
      endpoint().impliedIssues,
      containsAll(<IssueInfo>[NotAcceptable.info, Internal.info, Unavailable.info, DeadlineExceeded.info]),
    );
  });

  test('the implied kinds of an endpoint with no body have 6 statuses and 18 kinds', () {
    final implied = endpoint().impliedIssues;
    expect(implied.map((info) => info.status).toSet(), {400, 406, 422, 500, 503, 504});
    expect(implied, hasLength(18));
  });

  test('a body adds 400 Malformed, 408, 413 and 415', () {
    final codes = {
      'cadence.malformed',
      'cadence.request_timed_out',
      'cadence.payload_too_large',
      'cadence.unsupported_media_type',
    };
    expect(extra(endpoint(body: .required)), codes);
    expect(extra(endpoint(body: .optional)), codes);
  });

  test('a multipart body adds the kinds of FileUpload', () {
    final body = {
      'cadence.malformed',
      'cadence.request_timed_out',
      'cadence.payload_too_large',
      'cadence.unsupported_media_type',
    };
    final files = {'cadence.file_type_not_allowed', 'cadence.file_type_mismatch', 'cadence.invalid_image'};
    expect(extra(endpoint(body: .required, consumes: {'multipart/form-data'})), {...body, ...files});
    expect(extra(endpoint(body: .required, consumes: {'application/json'})), body);
  });

  test('authentication adds 401 and 403, and scopes add InsufficientScope', () {
    final codes = {
      'cadence.authentication_required',
      'cadence.authentication_invalid',
      'cadence.identity_unresolvable',
    };
    expect(extra(endpoint(authentication: .required)), codes);
    expect(extra(endpoint(authentication: .optional)), codes);
    expect(
      extra(
        endpoint(
          authentication: .required,
          access: const Access(scopes: {'products:write'}),
        ),
      ),
      {...codes, 'cadence.insufficient_scope'},
    );
  });

  test('a feature adds 402 PaymentRequired', () {
    expect(extra(endpoint(access: const Access(feature: 'refunds'))), {'cadence.payment_required'});
  });

  test('preconditions add 412 and 428', () {
    expect(extra(endpoint(preconditions: .ifMatchRequired)), {
      'cadence.precondition_failed',
      'cadence.precondition_required',
    });
  });

  test('idempotency that is required or optional adds 409 and 422', () {
    final codes = {'cadence.idempotency_in_progress', 'cadence.idempotency_key_reused'};
    expect(extra(endpoint(idempotency: const Idempotency.required())), codes);
    expect(extra(endpoint(idempotency: const Idempotency.optional())), codes);
    expect(extra(endpoint(idempotency: const Idempotency.notApplicable(reason: 'reads only'))), isEmpty);
  });

  test('the declared issues of the endpoint are not in the implied issues', () {
    const declared = Endpoint<Object?>(
      name: 'Example',
      method: HttpMethod.get,
      path: '/examples',
      incoming: RequestContract<Object?>(name: 'IncomingExample', read: readNothing),
      authentication: .none,
      responses: {},
      issues: {Forbidden.info},
    );
    expect(declared.impliedIssues, isNot(contains(Forbidden.info)));
  });

  group('documentedIssues', () {
    test('CreateProduct documents the statuses', () {
      expect(codesByStatus(createProduct).keys, [400, 401, 403, 406, 408, 409, 413, 415, 422, 500, 503, 504]);
    });

    for (final (status, codes) in [
      (400, containsAll(['shop.unknown_supplier', 'shop.publish_requires_image', 'cadence.malformed'])),
      (401, {'cadence.authentication_required', 'cadence.authentication_invalid'}),
      (403, {'cadence.forbidden', 'cadence.identity_unresolvable', 'cadence.insufficient_scope'}),
      (406, {'cadence.not_acceptable'}),
      (409, {'shop.sku_taken', 'shop.supplier_inactive', 'cadence.idempotency_in_progress'}),
      (413, {'cadence.payload_too_large'}),
      (415, {'cadence.unsupported_media_type'}),
      (422, containsAll(['cadence.idempotency_key_reused', 'cadence.required'])),
    ]) {
      test('CreateProduct documents the kinds of $status', () {
        expect(codesByStatus(createProduct)[status], codes);
      });
    }

    for (final info in {...createProduct.issues, ...createProduct.impliedIssues}) {
      test('the kind ${info.code} of CreateProduct is at its own status', () {
        expect(createProduct.documentedIssues[info.status], contains(info));
      });
    }

    test('CreateProduct documents each implied kind and its 5 declared kinds, one time each', () {
      expect(
        createProduct.documentedIssues.values.expand((infos) => infos),
        hasLength(createProduct.impliedIssues.length + 5),
      );
    });

    test('a ResponseSpec.problem adds its kinds at the status of the response', () {
      const declared = Endpoint<Object?>(
        name: 'Example',
        method: HttpMethod.get,
        path: '/examples',
        incoming: RequestContract<Object?>(name: 'IncomingExample', read: readNothing),
        authentication: .none,
        responses: {
          200: ResponseSpec.empty(),
          422: ResponseSpec.problem(issues: {skuTaken}),
        },
      );
      final documented = declared.documentedIssues;
      expect(documented[422], contains(skuTaken));
      expect(documented[409], isNull);
      expect(documented[200], isNull);
    });

    test('gives a map and sets that do not change', () {
      final documented = createProduct.documentedIssues;
      expect(() => documented[400]!.add(skuTaken), throwsUnsupportedError);
      expect(() => documented[418] = {}, throwsUnsupportedError);
    });
  });
}
