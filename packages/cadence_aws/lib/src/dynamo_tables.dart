/// The definitions of the DynamoDB tables that the stores share.
library;

/// The input of `CreateTable` for a table with the name [table]: the string key `pk`, and payment for each request.
///
/// The idempotency, rate limit, session and webhook stores use this form, so their tables stay the same.
Map<String, Object?> pkTableDefinition(String table) => {
  'TableName': table,
  'AttributeDefinitions': [
    {'AttributeName': 'pk', 'AttributeType': 'S'},
  ],
  'KeySchema': [
    {'AttributeName': 'pk', 'KeyType': 'HASH'},
  ],
  'BillingMode': 'PAY_PER_REQUEST',
};
