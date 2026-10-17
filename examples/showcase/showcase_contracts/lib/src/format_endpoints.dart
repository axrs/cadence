/// The endpoints of the formats: versions, codecs and compression. CORS applies to each route.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'messages.dart';

Checked<void> _readNothing(RequestReader r) => r.build(() {});

const _nothing = RequestContract<void>(name: 'IncomingNothing', read: _readNothing);
const _message = {200: ResponseSpec.of(OutgoingMessage.contract)};

/// The first API version of the showcase.
const v1 = ApiVersion.major(1);

/// The second API version of the showcase.
const v2 = ApiVersion.major(2);

/// `GET /formats/version` in version 1. Send `/v1/formats/version`, `API-Version: 1`, or no version.
const getVersionV1 = Endpoint<void>.get(
  '/formats/version',
  name: 'GetVersionV1',
  incoming: _nothing,
  authentication: Authentication.none,
  versions: Versions.range(from: v1, until: v2),
  responses: _message,
);

/// `GET /formats/version` from version 2. Send `/v2/formats/version` or `API-Version: 2`.
const getVersion = Endpoint<void>.get(
  '/formats/version',
  name: 'GetVersion',
  incoming: _nothing,
  authentication: Authentication.none,
  versions: Versions.from(v2),
  responses: _message,
);

/// `GET /formats/codecs`: JSON, or CBOR with `Accept: application/cbor`.
const getCodecs = Endpoint<void>.get(
  '/formats/codecs',
  name: 'GetCodecs',
  incoming: _nothing,
  authentication: Authentication.none,
  responses: _message,
);

/// `GET /formats/compressed`: a large message, compressed with gzip if the request has `Accept-Encoding: gzip`.
const getCompressed = Endpoint<void>.get(
  '/formats/compressed',
  name: 'GetCompressed',
  incoming: _nothing,
  authentication: Authentication.none,
  responses: _message,
);

/// Each endpoint of the formats.
const formatEndpoints = <Endpoint<Object?>>[getVersionV1, getVersion, getCodecs, getCompressed];
