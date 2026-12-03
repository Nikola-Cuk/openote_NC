import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openote/state/app_state.dart';
import 'package:openote/store/repository.dart';
import 'package:openote/ui/color_picker.dart';

void main() {
  testWidgets('pasting HEX refreshes the preview and applies without Enter', (t) async {
    final dir = Directory.systemTemp.createTempSync('onote_hex_picker_');
    final repo = (await t.runAsync(() => Repository.openAt(dir)))!;
    final app = AppState(repo);
    addTearDown(() {
      app.dispose();
      try { dir.deleteSync(recursive: true); } on FileSystemException { }
    });
    String? picked;
    await t.pumpWidget(MaterialApp(home: Scaffold(
      body: Builder(builder: (context) => TextButton(
        onPressed: () async {
          picked = await showOnoteColorPicker(context, app, initial: 'FF0000');
        },
        child: const Text('Choose colour'),
      )),
    )));
    await t.tap(find.text('Choose colour'));
    await t.pumpAndSettle();
    await t.tap(find.text('Mix your own colour'));
    await t.pumpAndSettle();

    final field = find.byType(TextField);
    final apply = find.widgetWithText(FilledButton, 'Apply');
    await t.ensureVisible(field);
    Future<void> paste(String text) async {
      await t.enterText(field, text);
      await t.pump();
    }

    final preview = find.byKey(const ValueKey('color-mixer-preview'));
    Color? previewColor() => (t.widget<Container>(preview).decoration as BoxDecoration).color;
    expect(previewColor(), const Color(0xFFFF0000));
    await paste('#0080ff');
    expect(previewColor()?.toARGB32(), 0xFF0080FF);
    await paste('#123');
    expect(t.widget<FilledButton>(apply).onPressed, isNull);
    await paste('  #3388cc80  ');
    expect(previewColor()?.toARGB32(), 0x803388CC);
    await t.tap(apply);
    await t.pumpAndSettle();
    expect(picked, '3388CC80');
    expect(app.customColors, contains('3388CC80'));
    repo.cancelPendingWorkspaceWrite();
  });
}
