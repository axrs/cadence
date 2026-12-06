import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import 'support/test_issue.dart';

const english = EnglishIssueMessages();

String messageOf(IssueKind kind) => english.message(Issue(kind));

/// Gives a message for the domain issue `test.sku_taken`, and the English message for the other issues.
final class ShopMessages extends EnglishIssueMessages {
  const ShopMessages();

  @override
  String message(Issue issue) => issue.code == 'test.sku_taken' ? 'The SKU is taken' : super.message(issue);
}

void main() {
  group('EnglishIssueMessages.message', () {
    final messages = <IssueKind, String>{
      const Malformed('json', offset: 12): 'The json is not well formed at byte 12',
      const Malformed('cbor'): 'The cbor is not well formed',
      const PayloadTooLarge(1): 'Must be at most 1 byte',
      const ResponseTooLarge(2): 'The response is larger than 2 bytes',
      const UnsupportedMediaType(null, []): 'A media type is required',
      const UnsupportedMediaType('text/xml', ['application/json']): 'The media type text/xml is not supported',
      const NotAcceptable('text/xml', ['application/json']): 'No media type in the Accept header is available',
      const NotImplemented('PROPFIND'): 'The method PROPFIND is not implemented',
      const MethodNotAllowed('DELETE', ['GET', 'HEAD']): 'The method DELETE is not allowed. Use GET, HEAD',
      const AuthenticationRequired(): 'Authentication is required',
      const AuthenticationInvalid('expired'): 'The credentials are not valid',
      const IdentityUnresolvable(): 'The identity cannot be resolved',
      const InsufficientUserAuthentication(Duration(minutes: 10)):
          'Authenticate again. The authentication must be at most 600 seconds old',
      const InsufficientScope(['refunds:write', 'orders:read'], []): 'Requires the scope refunds:write, orders:read',
      const Forbidden(): 'You do not have permission',
      const Forbidden(permission: 'refunds.create'): 'Requires the permission refunds.create',
      const PaymentRequired(): 'A payment is required',
      const PaymentRequired(plan: 'pro'): 'Requires the pro plan',
      const CrossSiteRequest(): 'A page of another site cannot send this request',
      const Required(): 'Required',
      const UnknownField('nmae'): 'Unknown field',
      const TypeMismatch(expected: .integer, received: .string): 'Must be an integer',
      const TypeMismatch(expected: .string, received: .integer): 'Must be a string',
      const NullNotAllowed(): 'Must not be null',
      const TooSmall(Bound(measure: .length, limit: 1)): 'Must be at least 1 character',
      const TooLarge(Bound(measure: .length, limit: 32)): 'Must be at most 32 characters',
      const TooSmall(Bound(measure: .value, limit: 0, inclusive: false)): 'Must be more than 0',
      const TooLarge(Bound(measure: .value, limit: 1.5, inclusive: false)): 'Must be less than 1.5',
      const TooLarge(Bound(measure: .value, limit: 99.0)): 'Must be at most 99',
      const TooSmall(Bound(measure: .items, limit: 1)): 'Must have at least 1 item',
      const TooLarge(Bound(measure: .items, limit: 10)): 'Must have at most 10 items',
      const TooLarge(Bound(measure: .bytes, limit: 1024)): 'Must be at most 1024 bytes',
      const TooLarge(Bound(measure: .scale, limit: 2)): 'Must have at most 2 decimal places',
      const TooSmall(Bound(measure: .pixels, limit: 16)): 'Must be at least 16 pixels',
      const NotMultipleOf(0.5): 'Must be a multiple of 0.5',
      const InvalidFormat(.email): 'Must be an email address',
      const InvalidFormat(.uuid): 'Must be a UUID',
      const InvalidFormat(.uri): 'Must be an absolute URI',
      const InvalidFormat(.timestamp): 'Must be an RFC 3339 timestamp',
      const InvalidFormat(.date): 'Must be a date in the form YYYY-MM-DD',
      const InvalidFormat(.decimal): 'Must be a decimal number',
      const InvalidFormat(.base64url): 'Must be base64url text',
      const InvalidFormat(Format.pattern('product_id')): 'Must be a product id',
      const InvalidFormat(Format.pattern('order_ref')): 'Must be an order ref',
      const NotOneOf(['card', 'invoice']): 'Must be one of: card, invoice',
      const NoVariantMatched(discriminator: 'type'): 'Does not match any variant',
      const DuplicateItem(3): 'Duplicates item 3',
      const DuplicateItem(3, by: 'sku'): 'Duplicates the sku of item 3',
      const Inconsistent(['startsAt', 'endsAt'], 'endsAfterStart'):
          'The fields startsAt, endsAt break the rule endsAfterStart',
      const FileTypeNotAllowed('application/pdf', ['image/png', 'image/jpeg']):
          'The file type application/pdf is not allowed. Use image/png, image/jpeg',
      const FileTypeMismatch(declared: 'image/png', sniffed: 'application/pdf'):
          'The file is application/pdf, not image/png',
      const InvalidImage(): 'The image cannot be read',
      const TooLarge(Bound(measure: .pixels, limit: 4096)): 'Must be at most 4096 pixels',
      const TooDeep(1): 'Must be nested at most 1 level',
      const TooDeep(8): 'Must be nested at most 8 levels',
      const TooManyIssues(100): 'There are more than 100 issues. Only the first are shown',
      const NotFound('product', id: 'prd_1'): 'The product does not exist',
      const Gone('product'): 'The product no longer exists',
      const Conflict(): 'Conflicts with the current state',
      const Conflict(reason: 'The order is closed'): 'The order is closed',
      const PreconditionRequired('If-Match'): 'The If-Match header is required',
      const PreconditionFailed('If-Match'): 'The If-Match condition failed',
      const IdempotencyInProgress(): 'A request with this idempotency key is in progress',
      const IdempotencyKeyReused(): 'The idempotency key was used for a different request',
      const UpstreamFailed('payments'): 'The upstream service payments failed',
      const UpstreamTimedOut('payments'): 'The upstream service payments did not respond in time',
      const UpstreamUnavailable('payments'): 'The upstream service payments is unavailable',
      const DeadlineExceeded(): 'The request took too long',
      const Unavailable(): 'The service is unavailable',
      const Internal(): 'An internal error occurred',
      const WorkClosed(): 'An internal error occurred',
    };

    for (final MapEntry(key: kind, value: text) in messages.entries) {
      test('${kind.code} ${kind.params}', () => expect(messageOf(kind), text));
    }

    test('an internal issue does not show its error', () {
      expect(messageOf(Unexpected(StateError('db password is hunter2'))), 'An internal error occurred');
    });

    test('a domain issue gets the title of its status', () {
      expect(messageOf(const TestIssue('test.sku_taken', status: 409)), 'The request conflicts with the current state');
    });

    test('an app can give the message of its domain issue', () {
      expect(const ShopMessages().message(issue('test.sku_taken')), 'The SKU is taken');
      expect(const ShopMessages().message(Issue(const Required())), 'Required');
    });
  });

  group('EnglishIssueMessages.title', () {
    for (final status in [400, 401, 402, 403, 404, 406, 409, 410, 412, 413, 415, 422, 428, 429, 500, 502, 503, 504]) {
      test('has a title of its own for the status $status, which cadence gives', () {
        expect(english.title(status), isNot(anyOf('The request failed', 'The server failed')));
      });
    }

    test('has a general title for another status', () {
      expect(english.title(418), 'The request failed');
      expect(english.title(507), 'The server failed');
    });
  });
}
