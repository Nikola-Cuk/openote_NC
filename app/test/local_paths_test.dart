import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openote/core/local_paths.dart';
import 'package:openote/core/platform_open.dart';
import 'package:openote/markdown/md_render.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/store/repository.dart';
import 'package:openote/ui/link_dialog.dart';
import 'package:openote/ui/local_path_links.dart';

import 'support/sqlite.dart';

void main() {
  final haveSqlite = initSqliteForTests();

  test('absolute paths keep whitespace, UNC shares and decoded file URLs', () {
    const text = 'Info\n  C:\\Work folder\\Daily files\n'
        r'Open "\\office\shared docs\Plan.docx", then C:\Tools\App.lnk.' '\n'
        'file:///D:/Setup%20files/Run.exe';
    final matches = localPathsIn(text).toList();
    expect(matches.map((match) => match.target), [
      r'C:\Work folder\Daily files',
      r'\\office\shared docs\Plan.docx',
      r'C:\Tools\App.lnk',
      r'D:\Setup files\Run.exe',
    ]);
    expect(text.substring(matches[1].start, matches[1].end),
        r'"\\office\shared docs\Plan.docx"');
    expect(normaliseLinkTarget(r'C:\Tools (x64)\Run.exe'),
        'file:///C:/Tools%20%28x64%29/Run.exe');
  });

  test('paths exclude relative paths, shell URIs, device namespaces and streams', () {
    for (final value in [
      r'.\Tools\App.exe',
      'shell:AppsFolder',
      'https://example.test/files/C:/Tools/App.exe',
      r'\\?\C:\Tools\App.exe',
      r'\\.\C:\Tools\App.exe',
      r'C:\Tools\App.exe:stream',
      r'C:\Tools\NUL.exe',
    ]) {
      expect(localPathTarget(value), isNull, reason: value);
      expect(localPathsIn(value), isEmpty, reason: value);
    }
  });

  testWidgets('pasted markdown paths open on click and shortcuts require confirmation',
      (tester) async {
    if (!haveSqlite) return markTestSkipped('sqlite unavailable');
    final dir = Directory.systemTemp.createTempSync('openote_local_paths_');
    final repo = (await tester.runAsync(() => Repository.openAt(dir)))!;
    final app = AppState(repo);
    addTearDown(() {
      PlatformOpen.debugLocalPathIsDirectory = null;
      PlatformOpen.debugHandOff = null;
      app.dispose();
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows may still be closing the workspace handles.
      }
    });
    const folder = r'C:\Work folder';
    const shortcut = r'C:\Tools\Launch.lnk';
    final calls = <String>[];
    PlatformOpen.debugLocalPathIsDirectory = (path) async => path == folder;
    PlatformOpen.debugHandOff = (path) async {
      calls.add(path);
      return true;
    };
    const style = TextStyle(fontSize: 14);
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: LocalPathScope(app: app, child: Column(children: [
        Text.rich(TextSpan(children: inlineSpans(folder, style, false))),
        Text.rich(TextSpan(children: inlineSpans(
          '[Launch](file:///C:/Tools/Launch.lnk)', style, false,
        ))),
      ])),
    )));
    expect(find.byType(LocalPathLink), findsNWidgets(2));
    expect(calls, isEmpty);
    await tester.tap(find.text(folder));
    await tester.pumpAndSettle();
    expect(calls, [folder]);
    await tester.tap(find.text('Launch'));
    await tester.pumpAndSettle();
    expect(find.text('Run this file?'), findsOneWidget);
    expect(calls, [folder]);
    await tester.tap(find.text('Run it'));
    await tester.pumpAndSettle();
    expect(calls, [folder, shortcut]);

    app.setTotalCommanderPath(r'C:\Total Commander\TOTALCMD64.EXE');
    app.setLocalFolderManager(LocalFolderManager.totalCommander);
    final reopened = (await tester.runAsync(() async {
      await repo.flushWorkspace();
      return Repository.openAt(dir);
    }))!;
    expect(reopened.getSetting('localFolderManager'), 'totalCommander');
    expect(reopened.getSetting('totalCommanderPath'), r'C:\Total Commander\TOTALCMD64.EXE');
  });
}
