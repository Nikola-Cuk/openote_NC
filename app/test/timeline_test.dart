import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show kSecondaryButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:openote/editor/timeline_block_view.dart';
import 'package:openote/editor/timeline_scale.dart';
import 'package:openote/model/models.dart';
import 'package:openote/model/timeline.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/store/repository.dart';

import 'support/sqlite.dart';

void main() {
  var haveSqlite = false;
  setUpAll(() => haveSqlite = initSqliteForTests());

  test('timeline tick lengths round-trip independently with legacy defaults', () {
    final legacy = TimelineScaleStyle.fromJson({'length': 42});
    expect(legacy.length, 42);
    expect(legacy.lengthDown, 7);
    const style = TimelineScaleStyle(length: 12, lengthDown: 38);
    final stored = TimelineScaleStyle.fromJson(style.toJson());
    expect(stored.length, 12);
    expect(stored.lengthDown, 38);
  });

  test('timeline events are ordered and each canvas link persists', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final dir = Directory.systemTemp.createTempSync('onote_timeline_');
    final repo = await Repository.openAt(dir);
    final notebook = await repo.createNotebook('Timeline');
    AppState.syncLogEnabled = false;
    final app = AppState(repo);
    try {
      await app.selectNotebook(notebook.id);
      final timelinePage = app.pageId!;
      app.addTimeline(const Offset(100, 200));
      final block = app.blocks.single;
      final first = TimelineEvent(title: 'Kickoff', day: DateTime(2027, 1, 9),
        details: const TimelineEventDetails(
          category: 'Planning', shape: TimelineShape.decision,
          accent: '112233', background: 'ddeeff', textColor: '337799',
          bold: false, note: 'Bring the draft', location: 'Office', url: 'https://example.com',
          showTitle: false, showNote: true, showUrl: true,
        ));
      final last = TimelineEvent(title: 'Delivery', day: DateTime(2027, 3, 11));
      app.saveTimelineEvent(block, last);
      app.saveTimelineEvent(block, first);
      expect(TimelineEvent.of(block).map((e) => e.title), ['Kickoff', 'Delivery']);

      await app.openTimelineCanvas(block, first);
      final canvas = app.pageId!;
      expect(canvas, isNot(timelinePage));
      expect(app.node(canvas)!.level, 1);
      app.addBlock(Block(
        type: BlockType.text, x: 44, y: 120, content: {'text': 'Event notes'},
      ));
      await app.selectPage(timelinePage);
      final reopened = app.blocks.single;
      expect(TimelineEvent.of(reopened).first.canvasPageId, canvas);
      expect(TimelineEvent.of(reopened).first.details.toJson(), first.details.toJson());
      expect(timelineCategories(reopened), containsAll([...defaultTimelineCategories, 'Planning']));
      app.saveTimelineEvent(reopened,
          TimelineEvent(id: first.id, title: first.title, day: first.day,
              details: const TimelineEventDetails(shape: TimelineShape.note)));
      expect(TimelineEvent.of(reopened).first.details.shape, TimelineShape.note);
      expect(TimelineEvent.of(reopened).first.canvasPageId, canvas);
      expect(timelineCategories(reopened), contains('Planning'));
      await app.openTimelineCanvas(reopened, first);
      expect(app.pageId, canvas);
      expect(app.blocks.single.content['text'], 'Event notes');
    } finally {
      app.dispose();
      AppState.syncLogEnabled = true;
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // A platform file handle may still be closing.
      }
    }
  });

  testWidgets('timeline can search fields and jump to a date between events', (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    late AppState app;
    final dir = Directory.systemTemp.createTempSync('onote_timeline_navigation_');
    AppState.syncLogEnabled = false;
    await t.runAsync(() async {
      final repo = await Repository.openAt(dir);
      final notebook = await repo.createNotebook('Navigation');
      app = AppState(repo);
      await app.selectNotebook(notebook.id);
      app.addTimeline(const Offset(100, 200));
    });
    addTearDown(() {
      app.dispose();
      AppState.syncLogEnabled = true;
      try { dir.deleteSync(recursive: true); } on FileSystemException { }
    });
    final block = app.blocks.single;
    for (var i = 0; i < 7; i++) {
      app.saveTimelineEvent(block, TimelineEvent(title: 'Event $i',
          day: DateTime(2027, 1, 9 + 2 * i),
          details: TimelineEventDetails(note: i == 6 ? 'unique location note' : '',
              shape: TimelineShape.values[i % TimelineShape.values.length])));
    }
    await t.pumpWidget(MaterialApp(home: Scaffold(body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(width: 400, height: 350,
        child: TimelineBlockView(block: block, app: app)),
    ))));
    expect(find.text('unique location note'), findsNothing);
    await t.enterText(find.byKey(const ValueKey('timeline-search')), 'unique');
    await t.pumpAndSettle();
    expect(find.text('1/1'), findsOneWidget);
    final scrollbar = t.widget<Scrollbar>(find.byKey(const ValueKey('timeline-track-scrollbar')));
    expect(scrollbar.controller!.offset, greaterThan(0));

    await t.tap(find.byTooltip('Go to date'));
    await t.pumpAndSettle();
    final calendar = find.byType(DatePickerDialog);
    await t.tap(find.descendant(of: calendar, matching: find.text('10')));
    await t.tap(find.descendant(of: calendar, matching: find.text('OK')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('timeline-goto-marker')), findsOneWidget);
    expect(scrollbar.controller!.offset, 0);
    app.cancelPendingSave();
  });

  testWidgets('timeline date boundaries zoom by period and enabled handles resize cards',
      (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    late AppState app;
    late Repository repo;
    final dir = Directory.systemTemp.createTempSync('onote_timeline_zoom_');
    AppState.syncLogEnabled = false;
    await t.runAsync(() async {
      repo = await Repository.openAt(dir);
      final notebook = await repo.createNotebook('Timeline zoom');
      app = AppState(repo);
      await app.selectNotebook(notebook.id);
      app.addTimeline(const Offset(100, 200));
    });
    addTearDown(() {
      app.dispose();
      AppState.syncLogEnabled = true;
      try { dir.deleteSync(recursive: true); } on FileSystemException { }
    });
    final block = app.blocks.single;
    final first = TimelineEvent(title: 'First date', day: DateTime(2026, 12, 1));
    final second = TimelineEvent(title: 'Second date', day: DateTime(2026, 12, 2),
        details: const TimelineEventDetails(shape: TimelineShape.circle));
    app.saveTimelineEvent(block, first);
    app.saveTimelineEvent(block, second);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(width: 720, height: 350, child: ListenableBuilder(
        listenable: app,
        builder: (_, __) => TimelineBlockView(block: block, app: app),
      )),
    ))));
    Finder keyed(String key, TimelineEvent event) => find.byKey(ValueKey('$key-${event.id}'));
    final firstCard = keyed('timeline-event', first);
    final secondCard = keyed('timeline-event', second);
    final separator = t.getRect(keyed('timeline-period-line', second));
    expect(separator.left, greaterThan(t.getRect(firstCard).right));
    expect(separator.right, lessThan(t.getRect(secondCard).left));
    final footer = keyed('timeline-period-label', second);
    expect(t.widget<Text>(footer).data, '02.12.2026');
    expect(t.widget<Text>(keyed('event-date', second)).data, '02.12.2026');
    final trackBody = find.byKey(const ValueKey('timeline-track-body'));
    final footerY = t.getTopLeft(footer).dy;
    expect(footerY, greaterThanOrEqualTo(t.getRect(trackBody).bottom));
    final scrollPoint = t.getTopRight(trackBody) + const Offset(-20, 70);
    await t.dragFrom(scrollPoint, const Offset(0, -60));
    await t.pumpAndSettle();
    expect(t.getTopLeft(footer).dy, footerY);
    await t.dragFrom(scrollPoint, const Offset(0, 60));
    await t.pumpAndSettle();

    final handle = keyed('timeline-resize', first);
    expect(handle, findsNothing);
    await t.tap(find.text(first.title));
    await t.pumpAndSettle();
    final setting = find.byKey(const ValueKey('timeline-show-resize-handle'));
    await t.ensureVisible(setting);
    await t.tap(setting);
    final horizontal = find.byKey(const ValueKey('timeline-horizontal-alignment'));
    await t.ensureVisible(horizontal);
    await t.tap(horizontal);
    await t.pumpAndSettle();
    await t.tap(find.text('Right').last);
    await t.pumpAndSettle();
    final vertical = find.byKey(const ValueKey('timeline-vertical-alignment'));
    await t.tap(vertical);
    await t.pumpAndSettle();
    await t.tap(find.text('Top').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(handle, findsOneWidget);
    final before = t.getSize(firstCard);
    await t.drag(handle, const Offset(36, -22));
    await t.pumpAndSettle();
    final enlarged = t.getSize(firstCard);
    expect(enlarged.width, greaterThan(before.width));
    expect(enlarged.height, greaterThan(before.height));
    await t.drag(handle, const Offset(-20, 12));
    await t.pumpAndSettle();
    final reduced = t.getSize(firstCard);
    expect(reduced.width, lessThan(enlarged.width));
    expect(reduced.height, lessThan(enlarged.height));
    expect(t.widget<Align>(keyed('timeline-content-alignment', first)).alignment,
        Alignment.topRight);
    final point = keyed('timeline-point', first);
    final beforeMove = t.getCenter(firstCard);
    final axisX = t.getCenter(point).dx;
    final distanceFromAxis = t.getCenter(point).dy - beforeMove.dy;
    final mouse = await t.startGesture(beforeMove, kind: PointerDeviceKind.mouse);
    await mouse.moveBy(const Offset(60, -16));
    await t.pump();
    await mouse.up();
    await t.pumpAndSettle();
    expect(t.getCenter(firstCard).dx, closeTo(beforeMove.dx + 60, 1));
    expect(t.getCenter(point).dy - t.getCenter(firstCard).dy,
        closeTo(distanceFromAxis + 16, 1));
    expect(t.getCenter(point).dx, axisX);
    expect(find.byKey(const ValueKey('timeline-event-connectors')), findsOneWidget);
    await t.runAsync(app.flushSave);
    final saved = repo.readPage(app.notebookId!, app.pageId!).blocks.single;
    final stored = TimelineEvent.of(saved).first.details;
    expect(stored.showResizeHandle, isTrue);
    expect(stored.width, reduced.width);
    expect(stored.height, reduced.height);
    expect(stored.offsetX, closeTo(60, 1));
    expect(stored.offsetY, closeTo(-16, 1));
    expect(stored.horizontal, TimelineHorizontal.right);
    expect(stored.vertical, TimelineVertical.top);

    Future<void> zoom(String choice) async {
      await t.tap(find.byTooltip('Timeline zoom'));
      await t.pumpAndSettle();
      await t.tap(find.text(choice));
      await t.pumpAndSettle();
    }
    final firstLabel = keyed('timeline-period-label', first);
    await zoom('60% · Months');
    expect(t.widget<Text>(firstLabel).data, contains('Dec 2026'));
    expect(keyed('timeline-period-line', second), findsNothing);
    await zoom('32% · Years');
    expect(t.widget<Text>(firstLabel).data, '2026');
    expect(t.getSize(firstCard).width, lessThan(reduced.width));
    app.cancelPendingSave();
  });

  testWidgets('an earlier reminder date opens and focuses its timeline event', (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    late AppState app;
    final dir = Directory.systemTemp.createTempSync('onote_timeline_marker_');
    AppState.syncLogEnabled = false;
    await t.runAsync(() async {
      final repo = await Repository.openAt(dir);
      final notebook = await repo.createNotebook('Reminder marker');
      app = AppState(repo);
      await app.selectNotebook(notebook.id);
      app.addTimeline(const Offset(100, 200));
    });
    addTearDown(() {
      app.dispose();
      AppState.syncLogEnabled = true;
      try { dir.deleteSync(recursive: true); } on FileSystemException { }
    });
    final block = app.blocks.single;
    final event = TimelineEvent(title: 'Release', day: DateTime(2026, 12, 30),
      details: const TimelineEventDetails(offsetY: 95, offsetX: 290));
    final followUp = TimelineEvent(title: 'Follow up', day: DateTime(2026, 12, 31));
    final reminder = DateTime(2026, 12, 14, 9);
    await t.runAsync(() async {
      app.saveTimelineEvent(block, event, reminderAt: reminder, changeReminder: true);
      app.saveTimelineEvent(block, followUp);
    });
    await t.pumpWidget(MaterialApp(home: Scaffold(body: Align(
      alignment: Alignment.topLeft,
      child: SizedBox(width: 415, height: 350,
        child: TimelineBlockView(block: block, app: app)),
    ))));
    final mark = find.byKey(const ValueKey('timeline-reminder-14.12.2026'));
    final point = find.byKey(ValueKey('timeline-point-${event.id}'));
    final card = find.byKey(ValueKey('timeline-event-${event.id}'));
    final viewport = find.byKey(const ValueKey('timeline-track-scrollbar'));
    expect(find.text('14.12.2026'), findsOneWidget);
    expect(t.getCenter(mark).dx, lessThan(t.getCenter(point).dx));
    expect(t.getRect(viewport).overlaps(t.getRect(card)), isFalse);
    await t.tap(mark);
    await t.pumpAndSettle();
    expect(t.getRect(viewport).overlaps(t.getRect(card)), isTrue);
    expect(find.descendant(of: card, matching: find.byWidgetPredicate(
      (widget) => widget is Material && widget.elevation == 3,
    )), findsOneWidget);

    await t.runAsync(() async {
      app.saveTimelineEvent(block, followUp, reminderAt: reminder, changeReminder: true);
    });
    await t.pumpAndSettle();
    await t.ensureVisible(mark);
    await t.tap(mark);
    await t.pumpAndSettle();
    expect(find.text('Release · 30.12.2026'), findsOneWidget);
    expect(find.text('Follow up · 31.12.2026'), findsOneWidget);
    await t.tap(find.text('Follow up · 31.12.2026'));
    await t.pumpAndSettle();

    await t.runAsync(() async {
      app.saveTimelineEvent(block, event,
        reminderAt: DateTime(2027, 1, 2, 9), changeReminder: true);
      app.saveTimelineEvent(block, followUp, changeReminder: true);
    });
    await t.pumpAndSettle();
    final movedMarker = find.byKey(const ValueKey('timeline-reminder-02.01.2027'));
    expect(mark, findsNothing);
    expect(t.getCenter(movedMarker).dx, greaterThan(t.getCenter(point).dx));
    app.cancelPendingSave();
  });

  test('a sparse scale includes empty months and years without allocating them', () {
    final months = TimelineScaleLayout(TimelineScaleUnit.month, 60,
        [DateTime(2026, 12, 29), DateTime(2027, 3, 1)], [150, 150]);
    final january = TimelineScaleUnit.month.periodIndex(DateTime(2027, 1));
    expect(months.start(january + 1) - months.start(january), 60);
    expect(months.periodAt(months.start(january) + 1), january);
    expect(TimelineScaleUnit.month.date(january + 1), DateTime.utc(2027, 2));
    final years = TimelineScaleLayout(TimelineScaleUnit.year, 42,
        [DateTime(1700), DateTime(2500)], [150, 150]);
    expect(years.periodAt(years.start(2100)), 2100);
    expect(years.centers, hasLength(2));
  });

  testWidgets('show empty days and configure an arrow flow from an event menu', (t) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final dir = Directory.systemTemp.createTempSync('onote_timeline_timescale_');
    late AppState app;
    AppState.syncLogEnabled = false;
    await t.runAsync(() async {
      final repo = await Repository.openAt(dir);
      final notebook = await repo.createNotebook('Timescale');
      app = AppState(repo);
      await app.selectNotebook(notebook.id);
      app.addTimeline(const Offset(80, 100));
    });
    addTearDown(() {
      app.dispose();
      AppState.syncLogEnabled = true;
      try { dir.deleteSync(recursive: true); } on FileSystemException { }
    });
    final block = app.blocks.single;
    final start = TimelineEvent(title: 'Start', day: DateTime(2026, 12, 1));
    final end = TimelineEvent(title: 'End', day: DateTime(2026, 12, 3));
    app.saveTimelineEvent(block, start);
    app.saveTimelineEvent(block, end);
    await t.pumpWidget(MaterialApp(builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: true),
      child: child!,
    ), home: Scaffold(body: SizedBox(width: 720, height: 350,
      child: TimelineBlockView(block: block, app: app),
    ))));
    expect(find.text('02.12.2026'), findsNothing);
    final originalLabelY = t.getTopLeft(find.text('01.12.2026').last).dy;
    await t.tap(find.byTooltip('View timescale'));
    await t.pumpAndSettle();
    expect(find.text('02.12.2026'), findsOneWidget);
    final emptyDate = find.text('02.12.2026');
    expect(t.getTopLeft(emptyDate).dy, originalLabelY);
    final day = TimelineScaleUnit.day.periodIndex(DateTime(2026, 12, 2));
    final tick = find.byKey(ValueKey('timeline-period-line-scale-$day'));
    expect(t.getSize(tick).height, 32);
    await t.tap(find.byTooltip('Timescale settings'));
    await t.pumpAndSettle();
    await t.tap(find.text('Extend lines to the top'));
    await t.tap(find.text('Extend lines to the bottom'));
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(t.getSize(tick).height, greaterThan(100));
    final footerTick = find.byKey(ValueKey('timeline-period-footer-scale-$day'));
    expect(t.getRect(footerTick).bottom, t.getRect(emptyDate).top);
    expect(t.getTopLeft(emptyDate).dy, originalLabelY);
    expect(TimelineScaleStyle.fromJson(block.content[timelineScaleKey]).extendToBottom, isTrue);

    final card = find.byKey(ValueKey('timeline-event-${start.id}'));
    await t.tapAt(t.getCenter(card), buttons: kSecondaryButton);
    await t.pumpAndSettle();
    await t.tap(find.text('Connect to'));
    await t.pumpAndSettle();
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    final edge = timelineConnections(block).single;
    expect(edge.from, start.id);
    expect(edge.to, end.id);
    expect(edge.flow, DiagramFlow.forward);
    expect(find.byKey(const ValueKey('timeline-event-links')), findsOneWidget);
    expect(TimelineScaleStyle.fromJson(block.content[timelineScaleKey]).fullHeight, isTrue);
    app.removeTimelineEvent(block, end);
    expect(timelineConnections(block), isEmpty);
    expect(block.content[timelineConnectionsKey], isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
    app.cancelPendingSave();
  });

  test('a timeline reminder can be snoozed, rescheduled and dismissed', () async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final dir = Directory.systemTemp.createTempSync('onote_timeline_alarm_');
    final repo = await Repository.openAt(dir);
    final notebook = await repo.createNotebook('Timeline');
    AppState.syncLogEnabled = false;
    final app = AppState(repo);
    try {
      await app.selectNotebook(notebook.id);
      app.addTimeline(const Offset(100, 200));
      final block = app.blocks.single;
      final now = DateTime.now();
      final event = TimelineEvent(title: 'Send the report', day: now);
      app.saveTimelineEvent(block, event, changeReminder: true,
          reminderAt: now.subtract(const Duration(minutes: 1)));
      app.planner.startScheduler(now: now);
      final reminder = app.timelineReminder(block, event)!;
      expect(app.planner.pendingAlerts.single.title, 'Send the report');
      expect(reminder.blockId, block.id);
      expect(reminder.pageId, app.pageId);
      app.planner.snoozeAlert(reminder.id, const Duration(minutes: 10), now);
      expect(reminder.at, now.add(const Duration(minutes: 10)));
      expect(app.planner.pendingAlerts, isEmpty);

      app.planner.startScheduler(now: now.add(const Duration(minutes: 11)));
      expect(app.planner.pendingAlerts.single.id, reminder.id);
      final later = now.add(const Duration(days: 1));
      app.planner.rescheduleAlert(reminder.id, later);
      expect(reminder.at, later);
      expect(app.planner.pendingAlerts, isEmpty);
      app.planner.startScheduler(now: later.add(const Duration(minutes: 1)));
      app.planner.dismissAlert(reminder.id);
      expect(app.planner.pendingAlerts, isEmpty);
      expect(app.timelineReminder(block, event)!.dismissed, isTrue);
      app.removeTimelineEvent(block, event);
      expect(TimelineEvent.of(block), isEmpty);
      expect(app.timelineReminder(block, event), isNull);
    } finally {
      app.dispose();
      AppState.syncLogEnabled = true;
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // A platform file handle may still be closing.
      }
    }
  });
}
