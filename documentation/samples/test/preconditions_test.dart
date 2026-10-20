import 'dart:io' show HttpDate;

import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/guides/preconditions.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

// #docregion test
void main() {
  final created = DateTime.utc(2026, 12, 1, 9);
  late MkApp<WikiDeps> app;

  setUp(() {
    final home = WikiPage('home', 'Welcome', version: 1, updatedAt: created);
    app = MkApp(
      routes: wikiRoutes,
      dependencies: (pages: {'home': home}, clock: MkClock(DateTime.utc(2026, 12, 9))),
      work: const UnitOfWork.none(reason: 'the pages are in memory'),
    );
  });

  MkRequest put(String slug, String text) => MkRequest(HttpMethod.put, '/pages/$slug', data: {'text': text});

  test('a GET gives the validators and the cache rule, and a GET again with them gives 304', () async {
    final res = await app.send(MkRequest.get('/pages/home'));
    expect(res, hasHeader('etag', ['"home.1"']));
    expect(res, hasHeader('last-modified', [HttpDate.format(created)]));
    expect(res, hasHeader('cache-control', ['private, max-age=60']));
    expect(await app.send(MkRequest.get('/pages/home').header('if-none-match', '"home.1"')), hasStatus(304));
    final since = MkRequest.get('/pages/home').header('if-modified-since', HttpDate.format(created));
    expect(await app.send(since), hasStatus(304));
  });

  test('a PUT with the current ETag replaces the page, and a PUT with an old ETag gets 412', () async {
    expect(await app.send(put('home', 'Hello').ifMatch('"home.1"')), hasHeader('etag', ['"home.2"']));
    final stale = await app.send(put('home', 'Hi').ifMatch('"home.1"'));
    expect(stale, allOf(hasProblem(status: 412), hasIssue(code: 'cadence.precondition_failed')));
  });

  test('If-None-Match: * makes a page only if it is not there', () async {
    expect(await app.send(put('faq', 'Questions').header('if-none-match', '*')), hasStatus(201));
    expect(await app.send(put('faq', 'Again').header('if-none-match', '*')), hasProblem(status: 412));
  });
}
// #enddocregion test
