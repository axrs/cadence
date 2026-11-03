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
  test('each endpoint has the validation kinds, 406, 500, 503 and 504', () {
    expect(Required.info.status, 422);
    expect(TooManyIssues.info.status, 400);
    final implied = endpoint().impliedIssues;
    expect(implied, containsAll(<IssueInfo>[Required.info, TypeMismatch.info, UnknownField.info, TooManyIssues.info]));
    expect(
      implied,
      containsAll(<IssueInfo>[NotAcceptable.info, Internal.info, Unavailable.info, DeadlineExceeded.info]),
    );
    expect({for (final info in implied) info.status}, {400, 406, 422, 500, 503, 504});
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
    test('CreateProduct documents the status map', () {
      final codes = codesByStatus(createProduct);
      expect(codes.keys, [400, 401, 403, 406, 408, 409, 413, 415, 422, 500, 503, 504]);
      expect(codes[400], containsAll(['shop.unknown_supplier', 'shop.publish_requires_image', 'cadence.malformed']));
      expect(codes[422], contains('cadence.required'));
      expect(codes[401], {'cadence.authentication_required', 'cadence.authentication_invalid'});
      expect(codes[403], {'cadence.forbidden', 'cadence.identity_unresolvable', 'cadence.insufficient_scope'});
      expect(codes[409], {'shop.sku_taken', 'shop.supplier_inactive', 'cadence.idempotency_in_progress'});
      expect(codes[422], containsAll(['cadence.idempotency_key_reused', 'cadence.required']));
      expect(codes[406], {'cadence.not_acceptable'});
      expect(codes[413], {'cadence.payload_too_large'});
      expect(codes[415], {'cadence.unsupported_media_type'});
    });

    test('each declared and each implied kind is at its own status', () {
      final documented = createProduct.documentedIssues;
      for (final info in {...createProduct.issues, ...createProduct.impliedIssues}) {
        expect(documented[info.status], contains(info), reason: info.code);
      }
      expect(documented.values.expand((infos) => infos), hasLength(createProduct.impliedIssues.length + 5));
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
