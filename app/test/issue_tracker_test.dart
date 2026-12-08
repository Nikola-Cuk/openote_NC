import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openote/model/issues.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/state/page_protection.dart';
import 'package:openote/store/repository.dart';
import 'package:openote/ui/issue_forms.dart';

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
    final sectionId = app.node(id)!.parentId!;
    final timelineId = (await app.ensureIssueTimeline())!;
    List<String> pageOrder() => app.pagesOf(sectionId).map((page) => page.id).toList();
    expect(pageOrder(), [timelineId, id, entryId, secondIssue]);
    expect(await app.ensureIssueTimeline(), timelineId);
    await app.selectPage(timelineId);
    final timeline = app.blocks.single;
    expect(app.canEditTimeline(timeline), isFalse);
    final event = app.timelineEvents(timeline).singleWhere((event) => event.id == id);
    expect(event.day, reportedAt);
    expect(event.details.note, IssueStatus.reported.label);
    await app.openTimelineCanvas(timeline, event);
    expect(app.pageId, id);
    final updated = IssueDetails.fromJson({
      ...details.toJson(), 'status': 'testing', 'author': 'Iva', 'dgpNumber': 'DGP-448',
      'emailLink': 'https://outlook.office.com/mail/deeplink/read/fixture',
    })!;
    expect(await app.updateIssue(id, 'Problem na terminalu', updated), isTrue);
    final saved = app.issueTrackerData().issues.firstWhere((issue) => issue.id == id).details;
    expect(saved.dgpNumber, 'DGP-448');
    expect(saved.author, 'Nikola');
    expect(saved.history.single.author, 'Iva');
    expect(saved.history.single.from, IssueStatus.reported);
    expect(saved.history.single.to, IssueStatus.testing);
    expect(saved.emailHeaders, 'Message-ID: local-test');
    expect(saved.emailLink, 'https://outlook.office.com/mail/deeplink/read/fixture');
    await app.selectPage(timelineId);
    final updatedEvent = app.timelineEvents(app.blocks.single)
        .singleWhere((event) => event.id == id);
    expect(updatedEvent.details.note, IssueStatus.testing.label);
    expect(updatedEvent.details.accent, IssueStatus.testing.color);
    app.sortSection(sectionId, order: PageSortOrder.aToZ);
    expect(pageOrder(), [timelineId, secondIssue, id, entryId]);
    app.sortSection(sectionId, order: PageSortOrder.zToA);
    expect(pageOrder(), [timelineId, id, entryId, secondIssue]);
    final closed = IssueDetails.fromJson({...details.toJson(), 'status': 'done'})!;
    expect(await app.updateIssue(id, 'Problem na terminalu', closed), isTrue);
    app.sortSection(sectionId, order: PageSortOrder.activeFirst);
    expect(pageOrder(), [timelineId, secondIssue, id, entryId]);
    app.sortSection(sectionId, order: PageSortOrder.closedFirst);
    expect(pageOrder(), [timelineId, id, entryId, secondIssue]);
    await app.deleteNode(timelineId);
    final restoredTimeline = (await app.ensureIssueTimeline())!;
    expect(pageOrder(), [restoredTimeline, id, entryId, secondIssue]);
    expect(await app.ensureIssueTimeline(), restoredTimeline);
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

  testWidgets('a work entry needs no separate summary', (tester) async {
    EntryDraft? entry;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (context) =>
        TextButton(onPressed: () async {
          entry = await editIssueEntry(context, 'issue-id', 'Nikola');
        }, child: const Text('Open form')),
    ))));
    await tester.tap(find.text('Open form'));
    await tester.pumpAndSettle();
    expect(find.text('Sažetak rada'), findsNothing);
    await tester.enterText(find.widgetWithText(TextFormField, 'Opis rada'), 'Proveren log\nDodat detalj');
    await tester.tap(find.text('Sačuvaj i otvori editor'));
    await tester.pumpAndSettle();
    expect(entry?.title, 'Proveren log');
    expect(entry?.description, 'Proveren log\nDodat detalj');
  });
}
