///
/// Generated file. Do not edit.
///
// coverage:ignore-file
// ignore_for_file: type=lint, unused_import
// dart format off

part of 'strings.g.dart';

// Path: <root>
typedef TranslationsEn = Translations; // ignore: unused_element
class Translations with BaseTranslations<AppLocale, Translations> {
	/// You can call this constructor and build your own translation instance of this locale.
	/// Constructing via the enum [AppLocale.build] is preferred.
	Translations({Map<String, Node>? overrides, PluralResolver? cardinalResolver, PluralResolver? ordinalResolver, TranslationMetadata<AppLocale, Translations>? meta})
		: assert(overrides == null, 'Set "translation_overrides: true" in order to enable this feature.'),
		  _meta = meta ?? TranslationMetadata(
		    locale: AppLocale.en,
		    overrides: overrides ?? {},
		    cardinalResolver: cardinalResolver,
		    ordinalResolver: ordinalResolver,
		  ) {
		_meta.setFlatMapFunction(_flatMapFunction);
	}

	/// Metadata for the translations of <en>.
	final TranslationMetadata<AppLocale, Translations> _meta;
	@override TranslationMetadata<AppLocale, Translations> get $meta => _meta;

	/// Access flat map
	dynamic operator[](String key) => _meta.getTranslation(key);

	late final Translations _root = this; // ignore: unused_field

	Translations $copyWith({TranslationMetadata<AppLocale, Translations>? meta}) => Translations(meta: meta ?? this.$meta);

	// Translations
	late final Translations$cadence$en cadence = Translations$cadence$en.internal(_root);
}

// Path: cadence
class Translations$cadence$en {
	Translations$cadence$en.internal(this._root);

	final Translations _root; // ignore: unused_field

	// Translations

	/// en: 'The {format} is not well formed'
	String malformed({required Object format}) => 'The ${format} is not well formed';

	/// en: 'The {format} is not well formed at byte {offset}'
	String malformedAtByte({required Object format, required Object offset}) => 'The ${format} is not well formed at byte ${offset}';

	/// en: 'The field {path} cannot be selected. Select some of: {allowed}'
	String fieldNotSelectable({required Object path, required Object allowed}) => 'The field ${path} cannot be selected. Select some of: ${allowed}';

	/// en: '(one) {Must be at most {n} byte} (other) {Must be at most {n} bytes}'
	String payloadTooLarge({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Must be at most ${n} byte',
		other: 'Must be at most ${n} bytes',
	);

	/// en: '(one) {The body stopped for more than {n} millisecond. Send the body without a long pause} (other) {The body stopped for more than {n} milliseconds. Send the body without a long pause}'
	String requestTimedOut({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'The body stopped for more than ${n} millisecond. Send the body without a long pause',
		other: 'The body stopped for more than ${n} milliseconds. Send the body without a long pause',
	);

	/// en: '(one) {The response is larger than {n} byte} (other) {The response is larger than {n} bytes}'
	String responseTooLarge({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'The response is larger than ${n} byte',
		other: 'The response is larger than ${n} bytes',
	);

	/// en: 'A media type is required'
	String get mediaTypeRequired => 'A media type is required';

	/// en: 'The media type {received} is not supported'
	String unsupportedMediaType({required Object received}) => 'The media type ${received} is not supported';

	/// en: 'No media type in the Accept header is available'
	String get notAcceptable => 'No media type in the Accept header is available';

	/// en: 'The method {method} is not implemented'
	String notImplemented({required Object method}) => 'The method ${method} is not implemented';

	/// en: 'The method {method} is not allowed. Use {allowed}'
	String methodNotAllowed({required Object method, required Object allowed}) => 'The method ${method} is not allowed. Use ${allowed}';

	/// en: 'Authentication is required'
	String get authenticationRequired => 'Authentication is required';

	/// en: 'The credentials are not valid'
	String get authenticationInvalid => 'The credentials are not valid';

	/// en: '(one) {Authenticate again. The authentication must be at most {n} second old} (other) {Authenticate again. The authentication must be at most {n} seconds old}'
	String insufficientUserAuthentication({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Authenticate again. The authentication must be at most ${n} second old',
		other: 'Authenticate again. The authentication must be at most ${n} seconds old',
	);

	/// en: 'The identity cannot be resolved'
	String get identityUnresolvable => 'The identity cannot be resolved';

	/// en: 'Requires the scope {required}'
	String insufficientScope({required Object required}) => 'Requires the scope ${required}';

	/// en: 'You do not have permission'
	String get forbidden => 'You do not have permission';

	/// en: 'Requires the permission {permission}'
	String forbiddenPermission({required Object permission}) => 'Requires the permission ${permission}';

	/// en: 'A payment is required'
	String get paymentRequired => 'A payment is required';

	/// en: 'Requires the {plan} plan'
	String paymentRequiredPlan({required Object plan}) => 'Requires the ${plan} plan';

	/// en: 'A page of another site cannot send this request'
	String get crossSiteRequest => 'A page of another site cannot send this request';

	/// en: '(one) {Too many requests. Try again in {n} second} (other) {Too many requests. Try again in {n} seconds}'
	String rateLimited({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Too many requests. Try again in ${n} second',
		other: 'Too many requests. Try again in ${n} seconds',
	);

	/// en: 'The quota {policy} is used. It starts again at {resetsAt}'
	String quotaExceeded({required Object policy, required Object resetsAt}) => 'The quota ${policy} is used. It starts again at ${resetsAt}';

	/// en: 'Required'
	String get required => 'Required';

	/// en: 'Unknown field'
	String get unknownField => 'Unknown field';

	/// en: 'Must be a string'
	String get typeMismatchString => 'Must be a string';

	/// en: 'Must be an integer'
	String get typeMismatchInteger => 'Must be an integer';

	/// en: 'Must be a number'
	String get typeMismatchNumber => 'Must be a number';

	/// en: 'Must be a boolean'
	String get typeMismatchBoolean => 'Must be a boolean';

	/// en: 'Must be an object'
	String get typeMismatchObject => 'Must be an object';

	/// en: 'Must be an array'
	String get typeMismatchArray => 'Must be an array';

	/// en: 'Must be bytes'
	String get typeMismatchBytes => 'Must be bytes';

	/// en: 'Must be null'
	String get typeMismatchNullValue => 'Must be null';

	/// en: 'Must not be null'
	String get nullNotAllowed => 'Must not be null';

	/// en: 'Must be at least {limit}'
	String tooSmallValueAtLeast({required Object limit}) => 'Must be at least ${limit}';

	/// en: '(one) {Must be at least {n} character} (other) {Must be at least {n} characters}'
	String tooSmallLengthAtLeast({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Must be at least ${n} character',
		other: 'Must be at least ${n} characters',
	);

	/// en: '(one) {Must be at least {n} byte} (other) {Must be at least {n} bytes}'
	String tooSmallBytesAtLeast({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Must be at least ${n} byte',
		other: 'Must be at least ${n} bytes',
	);

	/// en: '(one) {Must be at least {n} pixel} (other) {Must be at least {n} pixels}'
	String tooSmallPixelsAtLeast({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Must be at least ${n} pixel',
		other: 'Must be at least ${n} pixels',
	);

	/// en: '(one) {Must have at least {n} item} (other) {Must have at least {n} items}'
	String tooSmallItemsAtLeast({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Must have at least ${n} item',
		other: 'Must have at least ${n} items',
	);

	/// en: '(one) {Must have at least {n} decimal place} (other) {Must have at least {n} decimal places}'
	String tooSmallScaleAtLeast({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Must have at least ${n} decimal place',
		other: 'Must have at least ${n} decimal places',
	);

	/// en: 'Must be more than {limit}'
	String tooSmallValueMoreThan({required Object limit}) => 'Must be more than ${limit}';

	/// en: '(one) {Must be more than {n} character} (other) {Must be more than {n} characters}'
	String tooSmallLengthMoreThan({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Must be more than ${n} character',
		other: 'Must be more than ${n} characters',
	);

	/// en: '(one) {Must be more than {n} byte} (other) {Must be more than {n} bytes}'
	String tooSmallBytesMoreThan({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Must be more than ${n} byte',
		other: 'Must be more than ${n} bytes',
	);

	/// en: '(one) {Must be more than {n} pixel} (other) {Must be more than {n} pixels}'
	String tooSmallPixelsMoreThan({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Must be more than ${n} pixel',
		other: 'Must be more than ${n} pixels',
	);

	/// en: '(one) {Must have more than {n} item} (other) {Must have more than {n} items}'
	String tooSmallItemsMoreThan({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Must have more than ${n} item',
		other: 'Must have more than ${n} items',
	);

	/// en: '(one) {Must have more than {n} decimal place} (other) {Must have more than {n} decimal places}'
	String tooSmallScaleMoreThan({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Must have more than ${n} decimal place',
		other: 'Must have more than ${n} decimal places',
	);

	/// en: 'Must be at most {limit}'
	String tooLargeValueAtMost({required Object limit}) => 'Must be at most ${limit}';

	/// en: '(one) {Must be at most {n} character} (other) {Must be at most {n} characters}'
	String tooLargeLengthAtMost({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Must be at most ${n} character',
		other: 'Must be at most ${n} characters',
	);

	/// en: '(one) {Must be at most {n} byte} (other) {Must be at most {n} bytes}'
	String tooLargeBytesAtMost({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Must be at most ${n} byte',
		other: 'Must be at most ${n} bytes',
	);

	/// en: '(one) {Must be at most {n} pixel} (other) {Must be at most {n} pixels}'
	String tooLargePixelsAtMost({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Must be at most ${n} pixel',
		other: 'Must be at most ${n} pixels',
	);

	/// en: '(one) {Must have at most {n} item} (other) {Must have at most {n} items}'
	String tooLargeItemsAtMost({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Must have at most ${n} item',
		other: 'Must have at most ${n} items',
	);

	/// en: '(one) {Must have at most {n} decimal place} (other) {Must have at most {n} decimal places}'
	String tooLargeScaleAtMost({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Must have at most ${n} decimal place',
		other: 'Must have at most ${n} decimal places',
	);

	/// en: 'Must be less than {limit}'
	String tooLargeValueLessThan({required Object limit}) => 'Must be less than ${limit}';

	/// en: '(one) {Must be less than {n} character} (other) {Must be less than {n} characters}'
	String tooLargeLengthLessThan({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Must be less than ${n} character',
		other: 'Must be less than ${n} characters',
	);

	/// en: '(one) {Must be less than {n} byte} (other) {Must be less than {n} bytes}'
	String tooLargeBytesLessThan({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Must be less than ${n} byte',
		other: 'Must be less than ${n} bytes',
	);

	/// en: '(one) {Must be less than {n} pixel} (other) {Must be less than {n} pixels}'
	String tooLargePixelsLessThan({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Must be less than ${n} pixel',
		other: 'Must be less than ${n} pixels',
	);

	/// en: '(one) {Must have less than {n} item} (other) {Must have less than {n} items}'
	String tooLargeItemsLessThan({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Must have less than ${n} item',
		other: 'Must have less than ${n} items',
	);

	/// en: '(one) {Must have less than {n} decimal place} (other) {Must have less than {n} decimal places}'
	String tooLargeScaleLessThan({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Must have less than ${n} decimal place',
		other: 'Must have less than ${n} decimal places',
	);

	/// en: 'Must be a multiple of {step}'
	String notMultipleOf({required Object step}) => 'Must be a multiple of ${step}';

	/// en: 'Must be {aName}'
	String invalidFormatPattern({required Object aName}) => 'Must be ${aName}';

	/// en: 'Must be an email address'
	String get invalidFormatEmail => 'Must be an email address';

	/// en: 'Must be a UUID'
	String get invalidFormatUuid => 'Must be a UUID';

	/// en: 'Must be an absolute URI'
	String get invalidFormatUri => 'Must be an absolute URI';

	/// en: 'Must be an RFC 3339 timestamp'
	String get invalidFormatTimestamp => 'Must be an RFC 3339 timestamp';

	/// en: 'Must be a date in the form YYYY-MM-DD'
	String get invalidFormatDate => 'Must be a date in the form YYYY-MM-DD';

	/// en: 'Must be a decimal number'
	String get invalidFormatDecimal => 'Must be a decimal number';

	/// en: 'Must be base64url text'
	String get invalidFormatBase64url => 'Must be base64url text';

	/// en: 'Must be an API version'
	String get invalidFormatApiVersion => 'Must be an API version';

	/// en: 'Must be a {name}'
	String invalidFormat({required Object name}) => 'Must be a ${name}';

	/// en: 'Must be one of: {allowed}'
	String notOneOf({required Object allowed}) => 'Must be one of: ${allowed}';

	/// en: 'Does not match any variant'
	String get noVariantMatched => 'Does not match any variant';

	/// en: 'Duplicates item {index}'
	String duplicateItem({required Object index}) => 'Duplicates item ${index}';

	/// en: 'Duplicates the {by} of item {index}'
	String duplicateItemBy({required Object by, required Object index}) => 'Duplicates the ${by} of item ${index}';

	/// en: 'The fields {fields} break the rule {rule}'
	String inconsistent({required Object fields, required Object rule}) => 'The fields ${fields} break the rule ${rule}';

	/// en: 'The file type {received} is not allowed. Use {allowed}'
	String fileTypeNotAllowed({required Object received, required Object allowed}) => 'The file type ${received} is not allowed. Use ${allowed}';

	/// en: 'The file is {sniffed}, not {declared}'
	String fileTypeMismatch({required Object sniffed, required Object declared}) => 'The file is ${sniffed}, not ${declared}';

	/// en: 'The image cannot be read'
	String get invalidImage => 'The image cannot be read';

	/// en: '(one) {Must be nested at most {n} level} (other) {Must be nested at most {n} levels}'
	String tooDeep({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'Must be nested at most ${n} level',
		other: 'Must be nested at most ${n} levels',
	);

	/// en: 'The cursor is not valid. Start again from the first page'
	String get invalidCursor => 'The cursor is not valid. Start again from the first page';

	/// en: 'The cursor is for a different {part}'
	String cursorMismatch({required Object part}) => 'The cursor is for a different ${part}';

	/// en: 'The cursor expired. Start again from the first page'
	String get cursorExpired => 'The cursor expired. Start again from the first page';

	/// en: '(one) {There are more than {n} issue. Only the first are shown} (other) {There are more than {n} issues. Only the first are shown}'
	String tooManyIssues({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n,
		one: 'There are more than ${n} issue. Only the first are shown',
		other: 'There are more than ${n} issues. Only the first are shown',
	);

	/// en: 'There is no {resource} with this id'
	String notFound({required Object resource}) => 'There is no ${resource} with this id';

	/// en: 'The {resource} no longer exists'
	String gone({required Object resource}) => 'The ${resource} no longer exists';

	/// en: 'Conflicts with the current state'
	String get conflict => 'Conflicts with the current state';

	/// en: '{reason}'
	String conflictReason({required Object reason}) => '${reason}';

	/// en: 'The {header} header is required'
	String preconditionRequired({required Object header}) => 'The ${header} header is required';

	/// en: 'The {header} condition failed'
	String preconditionFailed({required Object header}) => 'The ${header} condition failed';

	/// en: 'A request with this idempotency key is in progress'
	String get idempotencyInProgress => 'A request with this idempotency key is in progress';

	/// en: 'The idempotency key was used for a different request'
	String get idempotencyKeyReused => 'The idempotency key was used for a different request';

	/// en: 'The upstream service {service} failed'
	String upstreamFailed({required Object service}) => 'The upstream service ${service} failed';

	/// en: 'The upstream service {service} did not respond in time'
	String upstreamTimedOut({required Object service}) => 'The upstream service ${service} did not respond in time';

	/// en: 'The upstream service {service} is unavailable'
	String upstreamUnavailable({required Object service}) => 'The upstream service ${service} is unavailable';

	/// en: 'The request took too long'
	String get deadlineExceeded => 'The request took too long';

	/// en: 'The service is unavailable'
	String get unavailable => 'The service is unavailable';

	/// en: 'An API version is required. Give it in {sources}'
	String versionRequired({required Object sources}) => 'An API version is required. Give it in ${sources}';

	/// en: 'The API version {requested} is not supported. Use {supported}'
	String unsupportedVersion({required Object requested, required Object supported}) => 'The API version ${requested} is not supported. Use ${supported}';

	/// en: 'The API versions in {sources} do not agree'
	String versionConflict({required Object sources}) => 'The API versions in ${sources} do not agree';

	/// en: 'The API version {version} was retired on {sunset}'
	String versionRetired({required Object version, required Object sunset}) => 'The API version ${version} was retired on ${sunset}';

	/// en: 'An internal error occurred'
	String get internal => 'An internal error occurred';

	/// en: 'The request is invalid'
	String get title400 => 'The request is invalid';

	/// en: 'Authentication is required'
	String get title401 => 'Authentication is required';

	/// en: 'A payment is required'
	String get title402 => 'A payment is required';

	/// en: 'The request is forbidden'
	String get title403 => 'The request is forbidden';

	/// en: 'The resource was not found'
	String get title404 => 'The resource was not found';

	/// en: 'The method is not allowed'
	String get title405 => 'The method is not allowed';

	/// en: 'No acceptable media type is available'
	String get title406 => 'No acceptable media type is available';

	/// en: 'The request conflicts with the current state'
	String get title409 => 'The request conflicts with the current state';

	/// en: 'The resource is gone'
	String get title410 => 'The resource is gone';

	/// en: 'A precondition failed'
	String get title412 => 'A precondition failed';

	/// en: 'The content is too large'
	String get title413 => 'The content is too large';

	/// en: 'The media type is not supported'
	String get title415 => 'The media type is not supported';

	/// en: 'The request cannot be processed'
	String get title422 => 'The request cannot be processed';

	/// en: 'A precondition is required'
	String get title428 => 'A precondition is required';

	/// en: 'Too many requests'
	String get title429 => 'Too many requests';

	/// en: 'An internal error occurred'
	String get title500 => 'An internal error occurred';

	/// en: 'The method is not implemented'
	String get title501 => 'The method is not implemented';

	/// en: 'An upstream service failed'
	String get title502 => 'An upstream service failed';

	/// en: 'The service is unavailable'
	String get title503 => 'The service is unavailable';

	/// en: 'An upstream service timed out'
	String get title504 => 'An upstream service timed out';

	/// en: 'The server failed'
	String get titleServer => 'The server failed';

	/// en: 'The request failed'
	String get titleClient => 'The request failed';
}

/// The flat map containing all translations for locale <en>.
/// Only for edge cases! For simple maps, use the map function of this library.
///
/// The Dart AOT compiler has issues with very large switch statements,
/// so the map is split into smaller functions (512 entries each).
extension on Translations {
	dynamic _flatMapFunction(String path) {
		return switch (path) {
			'cadence.malformed' => ({required Object format}) => 'The ${format} is not well formed',
			'cadence.malformedAtByte' => ({required Object format, required Object offset}) => 'The ${format} is not well formed at byte ${offset}',
			'cadence.fieldNotSelectable' => ({required Object path, required Object allowed}) => 'The field ${path} cannot be selected. Select some of: ${allowed}',
			'cadence.payloadTooLarge' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Must be at most ${n} byte', other: 'Must be at most ${n} bytes', ), 
			'cadence.requestTimedOut' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'The body stopped for more than ${n} millisecond. Send the body without a long pause', other: 'The body stopped for more than ${n} milliseconds. Send the body without a long pause', ), 
			'cadence.responseTooLarge' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'The response is larger than ${n} byte', other: 'The response is larger than ${n} bytes', ), 
			'cadence.mediaTypeRequired' => 'A media type is required',
			'cadence.unsupportedMediaType' => ({required Object received}) => 'The media type ${received} is not supported',
			'cadence.notAcceptable' => 'No media type in the Accept header is available',
			'cadence.notImplemented' => ({required Object method}) => 'The method ${method} is not implemented',
			'cadence.methodNotAllowed' => ({required Object method, required Object allowed}) => 'The method ${method} is not allowed. Use ${allowed}',
			'cadence.authenticationRequired' => 'Authentication is required',
			'cadence.authenticationInvalid' => 'The credentials are not valid',
			'cadence.insufficientUserAuthentication' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Authenticate again. The authentication must be at most ${n} second old', other: 'Authenticate again. The authentication must be at most ${n} seconds old', ), 
			'cadence.identityUnresolvable' => 'The identity cannot be resolved',
			'cadence.insufficientScope' => ({required Object required}) => 'Requires the scope ${required}',
			'cadence.forbidden' => 'You do not have permission',
			'cadence.forbiddenPermission' => ({required Object permission}) => 'Requires the permission ${permission}',
			'cadence.paymentRequired' => 'A payment is required',
			'cadence.paymentRequiredPlan' => ({required Object plan}) => 'Requires the ${plan} plan',
			'cadence.crossSiteRequest' => 'A page of another site cannot send this request',
			'cadence.rateLimited' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Too many requests. Try again in ${n} second', other: 'Too many requests. Try again in ${n} seconds', ), 
			'cadence.quotaExceeded' => ({required Object policy, required Object resetsAt}) => 'The quota ${policy} is used. It starts again at ${resetsAt}',
			'cadence.required' => 'Required',
			'cadence.unknownField' => 'Unknown field',
			'cadence.typeMismatchString' => 'Must be a string',
			'cadence.typeMismatchInteger' => 'Must be an integer',
			'cadence.typeMismatchNumber' => 'Must be a number',
			'cadence.typeMismatchBoolean' => 'Must be a boolean',
			'cadence.typeMismatchObject' => 'Must be an object',
			'cadence.typeMismatchArray' => 'Must be an array',
			'cadence.typeMismatchBytes' => 'Must be bytes',
			'cadence.typeMismatchNullValue' => 'Must be null',
			'cadence.nullNotAllowed' => 'Must not be null',
			'cadence.tooSmallValueAtLeast' => ({required Object limit}) => 'Must be at least ${limit}',
			'cadence.tooSmallLengthAtLeast' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Must be at least ${n} character', other: 'Must be at least ${n} characters', ), 
			'cadence.tooSmallBytesAtLeast' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Must be at least ${n} byte', other: 'Must be at least ${n} bytes', ), 
			'cadence.tooSmallPixelsAtLeast' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Must be at least ${n} pixel', other: 'Must be at least ${n} pixels', ), 
			'cadence.tooSmallItemsAtLeast' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Must have at least ${n} item', other: 'Must have at least ${n} items', ), 
			'cadence.tooSmallScaleAtLeast' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Must have at least ${n} decimal place', other: 'Must have at least ${n} decimal places', ), 
			'cadence.tooSmallValueMoreThan' => ({required Object limit}) => 'Must be more than ${limit}',
			'cadence.tooSmallLengthMoreThan' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Must be more than ${n} character', other: 'Must be more than ${n} characters', ), 
			'cadence.tooSmallBytesMoreThan' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Must be more than ${n} byte', other: 'Must be more than ${n} bytes', ), 
			'cadence.tooSmallPixelsMoreThan' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Must be more than ${n} pixel', other: 'Must be more than ${n} pixels', ), 
			'cadence.tooSmallItemsMoreThan' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Must have more than ${n} item', other: 'Must have more than ${n} items', ), 
			'cadence.tooSmallScaleMoreThan' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Must have more than ${n} decimal place', other: 'Must have more than ${n} decimal places', ), 
			'cadence.tooLargeValueAtMost' => ({required Object limit}) => 'Must be at most ${limit}',
			'cadence.tooLargeLengthAtMost' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Must be at most ${n} character', other: 'Must be at most ${n} characters', ), 
			'cadence.tooLargeBytesAtMost' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Must be at most ${n} byte', other: 'Must be at most ${n} bytes', ), 
			'cadence.tooLargePixelsAtMost' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Must be at most ${n} pixel', other: 'Must be at most ${n} pixels', ), 
			'cadence.tooLargeItemsAtMost' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Must have at most ${n} item', other: 'Must have at most ${n} items', ), 
			'cadence.tooLargeScaleAtMost' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Must have at most ${n} decimal place', other: 'Must have at most ${n} decimal places', ), 
			'cadence.tooLargeValueLessThan' => ({required Object limit}) => 'Must be less than ${limit}',
			'cadence.tooLargeLengthLessThan' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Must be less than ${n} character', other: 'Must be less than ${n} characters', ), 
			'cadence.tooLargeBytesLessThan' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Must be less than ${n} byte', other: 'Must be less than ${n} bytes', ), 
			'cadence.tooLargePixelsLessThan' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Must be less than ${n} pixel', other: 'Must be less than ${n} pixels', ), 
			'cadence.tooLargeItemsLessThan' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Must have less than ${n} item', other: 'Must have less than ${n} items', ), 
			'cadence.tooLargeScaleLessThan' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Must have less than ${n} decimal place', other: 'Must have less than ${n} decimal places', ), 
			'cadence.notMultipleOf' => ({required Object step}) => 'Must be a multiple of ${step}',
			'cadence.invalidFormatPattern' => ({required Object aName}) => 'Must be ${aName}',
			'cadence.invalidFormatEmail' => 'Must be an email address',
			'cadence.invalidFormatUuid' => 'Must be a UUID',
			'cadence.invalidFormatUri' => 'Must be an absolute URI',
			'cadence.invalidFormatTimestamp' => 'Must be an RFC 3339 timestamp',
			'cadence.invalidFormatDate' => 'Must be a date in the form YYYY-MM-DD',
			'cadence.invalidFormatDecimal' => 'Must be a decimal number',
			'cadence.invalidFormatBase64url' => 'Must be base64url text',
			'cadence.invalidFormatApiVersion' => 'Must be an API version',
			'cadence.invalidFormat' => ({required Object name}) => 'Must be a ${name}',
			'cadence.notOneOf' => ({required Object allowed}) => 'Must be one of: ${allowed}',
			'cadence.noVariantMatched' => 'Does not match any variant',
			'cadence.duplicateItem' => ({required Object index}) => 'Duplicates item ${index}',
			'cadence.duplicateItemBy' => ({required Object by, required Object index}) => 'Duplicates the ${by} of item ${index}',
			'cadence.inconsistent' => ({required Object fields, required Object rule}) => 'The fields ${fields} break the rule ${rule}',
			'cadence.fileTypeNotAllowed' => ({required Object received, required Object allowed}) => 'The file type ${received} is not allowed. Use ${allowed}',
			'cadence.fileTypeMismatch' => ({required Object sniffed, required Object declared}) => 'The file is ${sniffed}, not ${declared}',
			'cadence.invalidImage' => 'The image cannot be read',
			'cadence.tooDeep' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'Must be nested at most ${n} level', other: 'Must be nested at most ${n} levels', ), 
			'cadence.invalidCursor' => 'The cursor is not valid. Start again from the first page',
			'cadence.cursorMismatch' => ({required Object part}) => 'The cursor is for a different ${part}',
			'cadence.cursorExpired' => 'The cursor expired. Start again from the first page',
			'cadence.tooManyIssues' => ({required num n}) => (_root.$meta.cardinalResolver ?? PluralResolvers.cardinal('en'))(n, one: 'There are more than ${n} issue. Only the first are shown', other: 'There are more than ${n} issues. Only the first are shown', ), 
			'cadence.notFound' => ({required Object resource}) => 'There is no ${resource} with this id',
			'cadence.gone' => ({required Object resource}) => 'The ${resource} no longer exists',
			'cadence.conflict' => 'Conflicts with the current state',
			'cadence.conflictReason' => ({required Object reason}) => '${reason}',
			'cadence.preconditionRequired' => ({required Object header}) => 'The ${header} header is required',
			'cadence.preconditionFailed' => ({required Object header}) => 'The ${header} condition failed',
			'cadence.idempotencyInProgress' => 'A request with this idempotency key is in progress',
			'cadence.idempotencyKeyReused' => 'The idempotency key was used for a different request',
			'cadence.upstreamFailed' => ({required Object service}) => 'The upstream service ${service} failed',
			'cadence.upstreamTimedOut' => ({required Object service}) => 'The upstream service ${service} did not respond in time',
			'cadence.upstreamUnavailable' => ({required Object service}) => 'The upstream service ${service} is unavailable',
			'cadence.deadlineExceeded' => 'The request took too long',
			'cadence.unavailable' => 'The service is unavailable',
			'cadence.versionRequired' => ({required Object sources}) => 'An API version is required. Give it in ${sources}',
			'cadence.unsupportedVersion' => ({required Object requested, required Object supported}) => 'The API version ${requested} is not supported. Use ${supported}',
			'cadence.versionConflict' => ({required Object sources}) => 'The API versions in ${sources} do not agree',
			'cadence.versionRetired' => ({required Object version, required Object sunset}) => 'The API version ${version} was retired on ${sunset}',
			'cadence.internal' => 'An internal error occurred',
			'cadence.title400' => 'The request is invalid',
			'cadence.title401' => 'Authentication is required',
			'cadence.title402' => 'A payment is required',
			'cadence.title403' => 'The request is forbidden',
			'cadence.title404' => 'The resource was not found',
			'cadence.title405' => 'The method is not allowed',
			'cadence.title406' => 'No acceptable media type is available',
			'cadence.title409' => 'The request conflicts with the current state',
			'cadence.title410' => 'The resource is gone',
			'cadence.title412' => 'A precondition failed',
			'cadence.title413' => 'The content is too large',
			'cadence.title415' => 'The media type is not supported',
			'cadence.title422' => 'The request cannot be processed',
			'cadence.title428' => 'A precondition is required',
			'cadence.title429' => 'Too many requests',
			'cadence.title500' => 'An internal error occurred',
			'cadence.title501' => 'The method is not implemented',
			'cadence.title502' => 'An upstream service failed',
			'cadence.title503' => 'The service is unavailable',
			'cadence.title504' => 'An upstream service timed out',
			'cadence.titleServer' => 'The server failed',
			'cadence.titleClient' => 'The request failed',
			_ => null,
		};
	}
}
