import 'package:flutter/material.dart';

import '../editor/live_markdown_controller.dart';
import '../state/app_state.dart';
import 'color_picker.dart';
import 'font_picker.dart';

TextAlign noteTextAlign(Object? align) => switch (align) {
  'center' => TextAlign.center,
  'right' => TextAlign.right,
  _ => TextAlign.left,
};

Future<double?> showTextSizePicker(BuildContext context) => showDialog<double>(
  context: context,
  builder: (context) => SimpleDialog(
    title: const Text('Font size'),
    children: [
      for (final size in const [8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48, 64, 72])
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, size.toDouble()),
          child: Text('$size pt'),
        ),
    ],
  ),
);

/// Write one run per line so the live and read renderers use the same source.
void formatTextSelection(LiveMarkdownController controller, TextSelection selection,
    String open, String close, ValueChanged<String> save) {
  final source = controller.text;
  final range = controller.visibleSelection(selection.start, selection.end);
  if (range.isCollapsed) return;
  final selected = range.textInside(source);
  final painted = selected.split('\n').map((line) {
    final text = line.trim();
    if (text.isEmpty) return line;
    return '${line.substring(0, line.indexOf(text))}$open$text$close'
        '${line.substring(line.lastIndexOf(text) + text.length)}';
  }).join('\n');
  final next = source.replaceRange(range.start, range.end, painted);
  if (next == source) return;
  controller.value = TextEditingValue(text: next,
    selection: TextSelection(baseOffset: range.start, extentOffset: range.start + painted.length));
  save(next);
}

List<ContextMenuButtonItem> selectionFormatMenu(
    BuildContext context, EditableTextState field, AppState? app,
    LiveMarkdownController controller, {
    required ValueChanged<String> save,
    required ValueChanged<TextAlign> align,
    void Function()? bold,
    void Function(String hex, bool background)? useColor,
}) {
  final selection = controller.selection;
  if (!selection.isValid || selection.isCollapsed) return const [];
  final source = controller.text;
  bool current() => context.mounted && controller.text == source;
  void format(String open, String close) {
    if (current()) formatTextSelection(controller, selection, open, close, save);
  }
  ContextMenuButtonItem item(String label, VoidCallback action) =>
      ContextMenuButtonItem(label: label, onPressed: () {
        field.hideToolbar();
        action();
      });
  return [
    item('Font…', () async {
      final font = await showFontPicker(context);
      if (font != null && font.isNotEmpty) {
        format('{{@${Uri.encodeComponent(font)} ', '}}');
      }
    }),
    item('Font size…', () async {
      final size = await showTextSizePicker(context);
      if (size != null) format('{{%$size ', '}}');
    }),
    if (app != null)
      for (final background in [false, true])
        item(background ? 'Text background…' : 'Text colour…', () async {
          final hex = await showOnoteColorPicker(context, app,
            title: background ? 'Text background' : 'Text colour');
          if (hex == null || !current()) return;
          if (useColor != null) {
            controller.selection = selection;
            useColor(hex, background);
          } else {
            format(background ? '{{=$hex ' : '{{#$hex ', '}}');
          }
        }),
    item('Align left', () => align(TextAlign.left)),
    item('Align center', () => align(TextAlign.center)),
    item('Align right', () => align(TextAlign.right)),
    item('Bold', () {
      if (bold != null) {
        bold();
      } else {
        final range = controller.visibleSelection(selection.start, selection.end);
        if (range.start >= 2 && range.end + 2 <= source.length &&
            source.substring(range.start - 2, range.start) == '**' &&
            source.substring(range.end, range.end + 2) == '**') {
          final next = source.replaceRange(range.start - 2, range.end + 2,
              range.textInside(source));
          controller.value = TextEditingValue(text: next, selection: TextSelection(
              baseOffset: range.start - 2, extentOffset: range.end - 2));
          save(next);
        } else {
          format('**', '**');
        }
      }
    }),
  ];
}
