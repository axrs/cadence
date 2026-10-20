/// The samples of the guide to CBOR, XML, forms and compression.
library;

import 'dart:io' show gzip;

import 'package:cadence/cadence.dart';
import 'package:cadence_cbor/cadence_cbor.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_xml/cadence_xml.dart';

import '../concepts/architecture.dart';
import 'security.dart';

// #docregion endpoint
/// `POST /notes`, for a JSON body, a CBOR body or an HTML form. Another media type gets `415`.
const addNoteFromForm = Endpoint<IncomingAddNote>.post(
  '/notes',
  name: 'AddNote',
  incoming: IncomingAddNote.contract,
  authentication: Authentication.none,
  idempotency: Idempotency.notApplicable(reason: 'a second note is harmless'),
  consumes: {'application/json', 'application/cbor', 'application/x-www-form-urlencoded'},
  responses: {200: ResponseSpec.of(Note.contract)},
);
// #enddocregion endpoint

// #docregion app
/// Builds the app with four codecs and `gzip`.
///
/// The order of the codecs is the order of the server: with no `Accept`, or with `*/*`, the response is JSON.
Checked<App<NotesDeps, NotesDeps>> buildMultiFormatApp(NotesDeps root) => App.build<NotesDeps, NotesDeps>(
  routes: codecRoutes,
  root: root,
  work: const UnitOfWork.none(reason: 'the notes are in memory'),
  codecs: codecRegistry,
  interceptors: [compression],
);

/// The codecs: JSON first, then CBOR and XML, and forms for the request bodies only.
final codecRegistry = CodecRegistry(const [
  JsonCodec(),
  CborCodec(),
  XmlCodec(),
  FormCodec(),
], fallback: const JsonCodec());

/// Compresses a response of 1024 bytes or more with `gzip`, if the client accepts it.
const compression = CompressionInterceptor<NotesDeps>([Compressor('gzip', _gzip)]);

List<int> _gzip(List<int> bytes) => gzip.encode(bytes);
// #enddocregion app

/// The routes of the sample.
final codecRoutes = <Route<Object?, NotesDeps>>[
  Route.of(getNote, (deps) => GetNoteHandler(deps.notes)),
  Route.of(addNoteFromForm, (deps) => AddNoteHandler(deps.notes)),
];
