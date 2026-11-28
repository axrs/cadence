/// The samples of the downloads in the guide to streamed responses: a `RawPayload` that answers a range.
library;

import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

Checked<String> _readId(RequestReader r) {
  final id = r.path('id', const TextRule());
  return r.build(() => id.value);
}

// #docregion endpoint
/// `GET /reports/:id`: the CSV of a report. A client can ask for a range, for example to continue a download.
const getReport = Endpoint<String>.get(
  '/reports/:id',
  name: 'GetReport',
  incoming: RequestContract(name: 'IncomingGetReport', read: _readId),
  authentication: .none,
  issues: {NotFound.info},
  responses: {200: ResponseSpec.empty(), 206: ResponseSpec.empty(), 416: ResponseSpec.empty()},
);
// #enddocregion endpoint

// #docregion bytes
/// Gives the CSV of a report as bytes. The version of the report is its strong `ETag`, so the engine answers a
/// range.
final class GetReportHandler extends ActionHandler<String> {
  /// Makes the handler with the [reports], by id.
  const GetReportHandler(this.reports);

  /// The text and the version of each report.
  final Map<String, ({String csv, int version})> reports;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    final report = reports[incoming];
    if (report == null) return Reply.fail(NotFound('report', id: incoming));
    return Reply.ok(
      RawPayload(EncodedBody.bytes(utf8.encode(report.csv), contentType: 'text/csv; charset=utf-8')),
      headers: Headers.of({'etag': '"$incoming-${report.version}"'}),
    );
  }
}
// #enddocregion bytes

// #docregion reader
/// Gives a large file of a [FileSource] as a stream. The function `readRange` reads only the bytes of a range.
Future<Reply> sendFile(FileSource files, String path) async {
  switch (await files.stat(path)) {
    case Fail(:final issues):
      return Reply.reject(issues);
    case Pass(value: null):
      return Reply.fail(NotFound('file', id: path));
    case Pass(value: final info?):
      return switch (await files.read(path)) {
        Fail(:final issues) => Reply.reject(issues),
        Pass(value: final stream) => Reply.ok(
          RawPayload(
            EncodedBody.stream(stream, contentType: 'application/octet-stream', length: info.size),
            readRange: (range) => files.read(path, range: range),
          ),
          headers: Headers.of({'etag': info.etag, 'last-modified': formatHttpDate(info.modified)}),
        ),
      };
  }
}
// #enddocregion reader

/// The routes of the reports.
List<Route<Object?, D>> reportRoutes<D>(Map<String, ({String csv, int version})> reports) => [
  Route.of(getReport, (_) => GetReportHandler(reports)),
];
