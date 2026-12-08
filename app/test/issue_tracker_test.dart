import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:openote/model/issues.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/state/page_protection.dart';
import 'package:openote/store/repository.dart';

import 'support/sqlite.dart';

void main() {
  var haveSqlite = false;
  setUpAll(() => haveSqlite = initSqliteForTests());

  test('tracker stores structured issues and dated canvas updates in one notebook', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final directory = Directory.systemTemp.createTempSync('openote_issues_');
    final repo = await Repository.openAt(directory);
    final first = await repo.createNotebook('Operations');
    final second = await repo.createNotebook('Personal');
    AppState.syncLogEnabled = false;
    final app = AppState(repo);
    addTearDown(() {
      app.dispose();
      AppState.syncLogEnabled = true;
      try { directory.deleteSync(recursive: true); } on FileSystemException { }
    });
    await app.selectNotebook(first.id);
    final reportedAt = DateTime(2026, 12, 7, 10, 30);
    final details = IssueDetails(reportedAt: reportedAt, reporter: 'Ana',
        environment: 'CroProdukcija', source: 'Email', author: 'Nikola',
        emailHeaders: 'Message-ID: local-test', system: 'Terminal');
    final id = (await app.createIssue('Problem na terminalu', details, 'Original transaction log'))!;
    expect(app.issueTrackerData().issues.single.details.reportedAt, reportedAt);
    final secondIssue = (await app.createIssue('Druga prijava', details, 'Drugi opis'))!;
    final entry = IssueEntry(issueId: id, at: reportedAt.add(const Duration(minutes: 30)), author: 'Iva');
    final entryId = (await app.addIssueEntry(id, 'Provera loga', entry, 'Network retry confirmed'))!;
    final records = app.issueTrackerData();
    expect(records.entries.single.entry.author, 'Iva');
    expect(app.issueContentMatches('retry'), contains(entryId));
    expect(app.readPage(entryId).blocks.single.content['text'], 'Network retry confirmed');
    expect(app.pagesOf(app.node(id)!.parentId!).map((page) => page.id), [id, entryId, secondIssue]);
    final updated = IssueDetails.fromJson({
      ...details.toJson(), 'status': 'testing', 'author': 'Iva', 'dgpNumber': 'DGP-448',
    })!;
    expect(await app.updateIssue(id, 'Problem na terminalu', updated), isTrue);
    final saved = app.issueTrackerData().issues.firstWhere((issue) => issue.id == id).details;
    expect(saved.dgpNumber, 'DGP-448');
    expect(saved.author, 'Nikola');
    expect(saved.history.single.author, 'Iva');
    expect(saved.history.single.from, IssueStatus.reported);
    expect(saved.history.single.to, IssueStatus.testing);
    expect(saved.emailHeaders, 'Message-ID: local-test');
    await app.selectNotebook(second.id);
    expect(app.issueTrackerData().issues, isEmpty);
    await app.selectNotebook(first.id);
    expect(app.issueTrackerData().issues, hasLength(2));
    app.protectNode(app.node(id)!.parentId!, 'tracker-test-pass', UnlockPolicy.always);
    expect(app.issueTrackerData().issues, isEmpty);
    expect(app.issueTrackerData().entries, isEmpty);
    expect(await app.createIssue('Locked section', details, ''), isNull);
    await repo.flushWorkspace();
  });
}
